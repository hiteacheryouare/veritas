//! Bills paid from a gift or tracked transit card: GC-2 on part payments,
//! bills with several lines and Mark Paid (docs/finance/loans.md LN-5, LN-16).

use veritas_domain::AccountRate;
use veritas_domain::{
	AccountId, AccountMeta, AccountMetaRow, Card, CardKind, CategoryId, CategoryKind, CategoryMeta,
	CategoryMetaRow, Money, NewAccountKind, Payee, PayeeId, PayeeMapping, Row, ScheduleId,
	TransactionId,
};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{
	Bill, BillAmount, BillDate, BillLine, Frequency, LinkedRows, PayRequest, Repeat, RepeatEnd,
	Rest,
};
use veritas_session::wallet::{
	CardEnvelope, CardPayee, CountedReload, Load, LoadSource, NewCard, NewCardBody, PaidAnotherWay,
	Purchase, WalletCommand,
};
use veritas_session::{bills, categories, rules, transactions};

use crate::books::{Books, CHK, GIFT, card, cat, cents, day, draft, household, look, txn};
use crate::gift_examples::{bank_file, dining_rule, rule};
use crate::rule::change_card;
use veritas_providers::RowAction;
use veritas_session::bill_offers::TowardBill;
use veritas_session::import::Choice;
use veritas_session::loans::{self, Parts, PaymentDraft};

const TODAY: &str = "2027-03-31";
const MARCH: &str = "2027-03";

fn repeating(start: &str, frequency: Frequency) -> BillDate {
	BillDate::Repeat(Repeat {
		start: day(start),
		interval: 1,
		frequency,
		patterns: Vec::new(),
		weekend: None,
		end: RepeatEnd::Never,
	})
}

fn club(account: &AccountId, amount: i64, date: BillDate) -> Bill {
	Bill {
		name: Some("Club".to_owned()),
		payee: None,
		account: Some(account.clone()),
		amount: BillAmount::Exact(cents(-amount)),
		date,
		category: Some(cat("dining")),
		posts_transaction: false,
	}
}

impl Books {
	fn bill(&mut self, id: &str, since: &str, bill: Bill, lines: &[BillLine]) {
		let (id, since, lines) = (ScheduleId::new(id), day(since), lines.to_vec());
		self.write(move |data| {
			let rows = bills::create_bill(data, &id, &bill, since)?;
			if lines.is_empty() {
				return Ok(rows);
			}
			bills::with_lines(data, &id, rows, &bill, &lines)
		});
	}

	fn next_due(&self, id: &str) -> Option<(String, i64)> {
		let data = self.data();
		let due = veritas_rules::due_dates(
			data,
			&LinkedRows::new(data),
			&ScheduleId::new(id),
			day(TODAY),
			day(TODAY),
		)
		.unwrap();
		let first = due.first()?;
		Some((
			first.date.to_string(),
			first.left.map_or(0, |left| left.low.minor().abs()),
		))
	}

	fn request(&self, id: &str, amount: i64, date: &str, rest: Rest) -> PayRequest {
		let (due, _) = self.next_due(id).expect("a date is due");
		PayRequest {
			occurrence: day(&due),
			showed: None,
			amount: cents(-amount),
			date: day(date),
			rest,
			lines: None,
			sides: veritas_rules::Sides::new(),
		}
	}

	/// Mark Paid, checked to be one undo step. Returns its row.
	fn pay(&mut self, id: &str, amount: i64, date: &str, rest: Rest, fund: bool) -> TransactionId {
		let request = self.request(id, amount, date, rest);
		let bill = ScheduleId::new(id);
		let before = self.data().clone();
		self.write(move |data| bills::pay_bill(data, &bill, &request, fund, day(TODAY), 1_000.0));
		let moved = self.moved();
		self.check_undo(&before);
		let paid = self
			.data()
			.bill_payments
			.keys()
			.find(|row| !before.bill_payments.contains_key(*row))
			.unwrap()
			.clone();
		assert!(self.recorded_once(&paid), "{moved:?}");
		paid
	}

	/// Every filed line a payment put on a card has one record, and nothing
	/// else of it does.
	fn recorded_once(&self, id: &TransactionId) -> bool {
		let data = self.data();
		let lines = transactions::children(data, id);
		let on_card = |account: &AccountId| {
			let holds =
				|card: &Card| !card.kind.is_face() && card.account.as_ref() == Some(account);
			data.cards.values().any(holds)
		};
		if lines.is_empty() {
			let row = &data.transactions[id];
			let far = row.transfer.as_ref();
			let sides = [Some(id), far].into_iter().flatten();
			let records = sides.filter(|id| data.card_moves.contains_key(*id)).count();
			return records == 1 || !on_card(&row.account);
		}
		!data.card_moves.contains_key(id)
			&& lines
				.iter()
				.all(|line| data.card_moves.contains_key(&line.id))
	}
}

fn with_card(kind: CardKind, envelope: &str) -> Books {
	let mut books = household(TODAY);
	books.stored(kind, "g", 5_000, "2027-03-01", envelope);
	books
}

#[test]
fn each_part_of_a_date_moves_its_own_budget_once() {
	for (kind, envelope) in [(CardKind::Gift, GIFT), (CardKind::Transit, "transit")] {
		let mut books = with_card(kind, envelope);
		let account = books.acct("g");
		let date = repeating("2027-03-10", Frequency::Monthly);
		books.bill("club", "2027-03-01", club(&account, 3_000, date), &[]);
		let part = books.pay("club", 1_000, "2027-03-10", StillDue, false);
		assert_eq!(books.moved(), [format!("{envelope} > dining 1000")]);
		assert_eq!(books.recorded(part.as_str()), Some(-1_000));
		assert_eq!(
			books.next_due("club"),
			Some(("2027-03-10".to_owned(), 2_000))
		);
		assert_eq!(books.available(MARCH, envelope), 4_000);

		let rest = books.pay("club", 2_000, "2027-03-20", ThatsAll, false);
		assert_eq!(books.recorded(rest.as_str()), Some(-2_000));
		assert_eq!(books.recorded(part.as_str()), Some(-1_000));
		assert_eq!(books.next_due("club").unwrap().0, "2027-04-10");
		assert_eq!(books.available(MARCH, envelope), 2_000);
		assert_eq!(books.available(MARCH, "dining"), 20_000);
		assert_eq!(books.balance("g"), 2_000);
	}
}

#[test]
fn changing_or_deleting_a_part_moves_its_budget_and_its_date_back_together() {
	let mut books = with_card(CardKind::Gift, GIFT);
	let account = books.acct("g");
	let date = repeating("2027-03-10", Frequency::Monthly);
	books.bill("club", "2027-03-01", club(&account, 3_000, date), &[]);
	let paid = books.pay("club", 3_000, "2027-03-10", ThatsAll, false);
	assert_eq!(books.available(MARCH, GIFT), 2_000);

	let before = books.data().clone();
	books.edit(paid.as_str(), |row| row.amount = cents(-1_200));
	assert_eq!(books.recorded(paid.as_str()), Some(-1_200));
	assert_eq!(books.available(MARCH, GIFT), 3_800);
	assert_eq!(
		books.next_due("club"),
		Some(("2027-03-10".to_owned(), 1_800))
	);
	books.check_undo(&before);

	let before = books.data().clone();
	books.delete(paid.as_str());
	assert_eq!(books.recorded(paid.as_str()), None);
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.available(MARCH, "dining"), 20_000);
	assert_eq!(
		books.next_due("club"),
		Some(("2027-03-10".to_owned(), 3_000))
	);
	books.check_undo(&before);
}

fn line(amount: Option<i64>, category: &str) -> BillLine {
	BillLine {
		amount: amount.map(cents),
		payee: None,
		category: Some(cat(category)),
		notes: None,
	}
}

#[test]
fn every_line_of_a_bill_moves_its_own_budget() {
	for posts in [false, true] {
		let mut books = with_card(CardKind::Gift, GIFT);
		let account = books.acct("g");
		let bill = Bill {
			posts_transaction: posts,
			..club(&account, 3_000, repeating("2027-03-10", Frequency::Monthly))
		};
		let lines = [line(Some(1_000), "dining"), line(None, "fun")];
		books.bill("club", "2027-03-01", bill, &lines);
		if posts {
			books.session.run_schedules(day(TODAY)).unwrap();
			assert_eq!(
				books.moved(),
				["gift-cards > dining 1000", "gift-cards > fun 2000"]
			);
		} else {
			books.pay("club", 1_500, "2027-03-10", StillDue, false);
			assert_eq!(books.available(MARCH, GIFT), 3_500);
			books.pay("club", 1_500, "2027-03-11", ThatsAll, false);
		}
		assert_eq!(books.budgeted(MARCH, "dining"), 1_000);
		assert_eq!(books.budgeted(MARCH, "fun"), 2_000);
		assert_eq!(books.available(MARCH, GIFT), 2_000);
		assert_eq!(books.available(MARCH, "fun"), 0);
	}
}

#[test]
fn rows_of_one_day_share_the_cards_envelope_in_file_order() {
	let shop = ("shop", "20270320", "-5.00");
	let club_row = ("club", "20270320", "-8.00");
	for (rows, moved) in [
		([shop, club_row], [500, 500]),
		([club_row, shop], [800, 200]),
	] {
		let mut books = household(TODAY);
		books.stored(CardKind::Gift, "g", 2_200, "2027-03-01", GIFT);
		let held = books.available(MARCH, GIFT);
		books.move_budget(MARCH, held - 1_200, GIFT, "groceries");
		dining_rule(&mut books);
		let date = repeating("2027-03-10", Frequency::Monthly);
		let bill = club(&books.acct("g"), 1_000, date);
		books.bill("club", "2027-03-01", bill, &[]);
		books.pay("club", 200, "2027-03-10", StillDue, false);
		let mut import = bank_file(&books, "g", &rows);
		import.choices = vec![Choice {
			row: rows.iter().position(|row| *row == club_row).unwrap(),
			action: RowAction::Add,
			existing: None,
			toward: Some(TowardBill {
				bill: ScheduleId::new("club"),
				date: day("2027-03-10"),
				rest: StillDue,
				sides: veritas_rules::Sides::new(),
			}),
		}];
		books.session.perform(&import).unwrap();
		assert_eq!(
			books.moved(),
			moved.map(|amount| format!("gift-cards > dining {amount}")),
			"{rows:?}"
		);
	}
}

#[test]
fn one_mark_paid_for_several_dates_moves_budget_once() {
	let mut books = with_card(CardKind::Transit, "transit");
	let account = books.acct("g");
	let date = repeating("2027-03-03", Frequency::Weekly);
	books.bill("club", "2027-03-01", club(&account, 500, date), &[]);
	let paid = books.pay("club", 2_000, "2027-03-24", ThatsAll, false);
	assert_eq!(books.recorded(paid.as_str()), Some(-2_000));
	assert_eq!(books.next_due("club").unwrap().0, "2027-03-31");
	assert_eq!(books.available(MARCH, "transit"), 3_000);
	assert_eq!(books.budgeted(MARCH, "dining"), 2_000);
}

#[test]
fn part_of_a_reload_bill_loads_the_card_by_that_part() {
	let mut books = with_card(CardKind::Gift, GIFT);
	let reload = Bill {
		payee: Some(books.to("g")),
		category: None,
		..club(
			&AccountId::new(CHK),
			2_000,
			repeating("2027-03-10", Frequency::Monthly),
		)
	};
	books.bill("reload", "2027-03-01", reload, &[]);
	books.pay("reload", 800, "2027-03-10", StillDue, false);
	assert_eq!(books.balance("g"), 5_800);
	assert_eq!(books.available(MARCH, GIFT), 5_800);
	books.pay("reload", 1_200, "2027-03-20", ThatsAll, false);
	assert_eq!(books.balance("g"), 7_000);
	assert_eq!(books.available(MARCH, GIFT), 7_000);
}

/// A loan owing 100,000 whose payments split: 300 interest, the rest principal.
fn with_loan(books: &mut Books) {
	with_loan_owing(books, 100_000, 360);
}

fn with_loan_owing(books: &mut Books, owed: i64, rate_bps: u32) {
	books.account("loan", NewAccountKind::Loan);
	books.enter("loan", "owed", "2027-01-01", -owed, None);
	books.write(|data| {
		let loan = AccountId::new("loan");
		let principal = CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: None,
			archived_on: None,
		};
		Ok(vec![
			Row::AccountRate(AccountRate::first(loan.clone(), i64::from(rate_bps) * 10_000).into()),
			Row::AccountMeta(AccountMetaRow {
				account: loan.clone(),
				meta: AccountMeta {
					label: Some("personal_loan".to_owned()),
					..data.account_meta.get(&loan).cloned().unwrap_or_default()
				},
			}),
			Row::CategoryMeta(CategoryMetaRow {
				category: cat("taxes"),
				meta: principal,
			}),
		])
	});
}

#[test]
fn a_loan_payment_from_a_card_never_budgets_its_principal_twice() {
	for (held, given, funded) in [(5_000, 1_700, 0), (1_100, 800, 900)] {
		let mut books = with_card(CardKind::Gift, GIFT);
		with_loan(&mut books);
		if held < 5_000 {
			books.move_budget(MARCH, 5_000 - held, GIFT, "groceries");
		}
		let account = books.acct("g");
		let bill = Bill {
			payee: Some(books.to("loan")),
			category: Some(cat("taxes")),
			..club(&account, 2_000, repeating("2027-03-10", Frequency::Monthly))
		};
		books.bill("loan", "2027-03-01", bill, &[]);
		let mut request = books.request("loan", 2_000, "2027-03-10", ThatsAll);
		let preview = |books: &Books, request: &PayRequest| {
			bills::preview_pay(
				books.data(),
				&veritas_rules::LinkedRows::new(books.data()),
				&ScheduleId::new("loan"),
				request,
				day(TODAY),
			)
			.unwrap()
		};
		let mut lines = preview(&books, &request).lines;
		assert_eq!(lines.len(), 2, "interest and principal");
		for line in &mut lines {
			line.category = Some(match line.part {
				Some(_) => CategoryId::new("bank-fees"),
				None => cat("taxes"),
			});
		}
		request.lines = Some(lines);
		let offered: Vec<i64> = preview(&books, &request)
			.funding
			.iter()
			.map(|offer| offer.budgeted.minor())
			.collect();
		let expected: Vec<i64> = (funded > 0).then_some(funded).into_iter().collect();
		assert_eq!(offered, expected, "what the card gives isn't offered again");
		let before = books.data().clone();
		let to_budget = books.to_budget(MARCH);
		books.write(move |data| {
			let id = ScheduleId::new("loan");
			bills::pay_bill(data, &id, &request, true, day(TODAY), 1_000.0)
		});
		assert_eq!(
			books.moved(),
			[
				"gift-cards > bank-fees 300".to_owned(),
				format!("gift-cards > taxes {given}"),
			]
		);
		assert_eq!(books.budgeted(MARCH, "taxes"), 1_700, "once");
		assert_eq!(books.available(MARCH, "taxes"), 0);
		assert_eq!(books.to_budget(MARCH), to_budget - funded);
		books.check_undo(&before);
	}
}

/// The budget cells, the set-asides and how each row reads, without the ids a
/// new row is given each time it's planned.
fn what_a_person_sees(
	data: &veritas_domain::BudgetData,
	classification: &veritas_reports::Classification,
) -> [Vec<String>; 3] {
	let cells = data.budget_cells.values().map(|cell| format!("{cell:?}"));
	let moves = data
		.card_moves
		.values()
		.map(|record| format!("{:?} {:?}", record.other, record.amount));
	let rows = classification
		.rows()
		.iter()
		.map(|row| format!("{} {:?} {:?}", row.date, row.kind(), row.amount));
	let mut seen = [cells.collect(), moves.collect(), rows.collect::<Vec<_>>()];
	seen.iter_mut().for_each(|part| part.sort());
	seen
}

/// A weekly 1,000 to the loan from the card, with its first date paid as 60 of
/// interest, filed in `interest`, and 940 of principal, and the rest waiting.
/// The card and its envelope are then at 4,000.
fn with_dates_waiting(interest: &str) -> Books {
	let mut books = with_card(CardKind::Gift, GIFT);
	with_loan(&mut books);
	let bill = Bill {
		payee: Some(books.to("loan")),
		category: Some(cat("taxes")),
		..club(
			&books.acct("g"),
			1_000,
			repeating("2027-03-01", Frequency::Weekly),
		)
	};
	books.bill("loan", "2027-03-01", bill, &[]);
	let mut request = books.request("loan", 1_000, "2027-03-01", ThatsAll);
	let id = ScheduleId::new("loan");
	let mut lines = bills::preview_pay(
		books.data(),
		&veritas_rules::LinkedRows::new(books.data()),
		&id,
		&request,
		day(TODAY),
	)
	.unwrap()
	.lines;
	for line in lines.iter_mut().filter(|line| line.part.is_some()) {
		line.category = Some(cat(interest));
	}
	request.lines = Some(lines);
	books.write(move |data| bills::pay_bill(data, &id, &request, false, day(TODAY), 1_000.0));
	assert_eq!(
		(books.balance("g"), books.available(MARCH, GIFT)),
		(4_000, 4_000)
	);
	books
}

/// A payment typed as one transfer to the loan, which the bill's rule links.
fn whole_payment(books: &Books) -> transactions::Draft {
	let mut typed = draft(&books.acct("g"), "2027-03-15", -1_000, Some("taxes"));
	typed.id = Some(txn("typed"));
	typed.payee = Some(books.to("loan"));
	typed
}

/// Each line of a payment from the top, with what its record says it moved.
fn lines_of(books: &Books, id: &str) -> Vec<(String, i64, Option<i64>)> {
	transactions::children(books.data(), &txn(id))
		.iter()
		.map(|line| {
			let category = line.category.as_ref().unwrap().to_string();
			(
				category,
				line.amount.minor(),
				books.recorded(line.id.as_str()),
			)
		})
		.collect()
}

fn line_of(category: &str, amount: i64, recorded: Option<i64>) -> (String, i64, Option<i64>) {
	(category.to_owned(), amount, recorded)
}

/// GC-2.4: in line order, the lower of the line, what the envelope can still
/// give and what's on the card. Deleting gives back what was recorded.
#[test]
fn a_linked_loan_payments_lines_take_only_what_the_card_can_give() {
	for (interest, card_is_low) in [
		("bank-fees", true),
		("bank-fees", false),
		(GIFT, true),
		(GIFT, false),
	] {
		for (left, first, second) in [(500, 60, 440), (40, 40, 0), (0, 0, 0)] {
			let mut books = with_dates_waiting(interest);
			if card_is_low {
				books.enter("g", "unfiled", "2027-03-02", left - 4_000, None);
			} else {
				books.move_budget(MARCH, 4_000 - left, GIFT, "groceries");
			}
			let cells = books.data().budget_cells.clone();
			books.save(whole_payment(&books));
			let own = interest == GIFT;
			assert_eq!(
				lines_of(&books, "typed"),
				[
					line_of(interest, -60, Some(if own { 0 } else { -first })),
					line_of("taxes", -940, Some(-second)),
				],
				"{interest}, {left} left"
			);
			books.delete("typed");
			for (key, cell) in &cells {
				let now = books.data().budget_cells[key].budgeted;
				assert_eq!(now, cell.budgeted, "{key:?}: {interest}, {left} left");
			}
		}
	}
}

/// GC-2.3, GC-2.6: nothing moves, and nothing says it did.
#[test]
fn a_linked_loan_payment_leaves_no_record_when_the_card_doesnt_move_budget() {
	for hides in [false, true] {
		let mut books = with_dates_waiting("bank-fees");
		if hides {
			books.write(|data| categories::set_category_hidden(data, &cat(GIFT), true));
		} else {
			change_card(&mut books, "g", GIFT, false);
		}
		let cells = books.data().budget_cells.clone();
		books.save(whole_payment(&books));
		assert_eq!(
			lines_of(&books, "typed"),
			[
				line_of("bank-fees", -60, None),
				line_of("taxes", -940, None)
			]
		);
		assert_eq!(books.moved(), [""; 0]);
		assert_eq!(books.data().budget_cells, cells);
	}
}

/// GC-2.6: linking a row already on the card splits it. Its lines run on the
/// envelope it recorded, and one that never moved budget still moves none.
#[test]
fn a_card_row_linked_later_is_divided_as_a_split() {
	for recorded in [true, false] {
		let mut books = with_dates_waiting("bank-fees");
		if !recorded {
			change_card(&mut books, "g", GIFT, false);
		}
		books.enter("g", "typed", "2027-03-15", -1_000, Some("taxes"));
		let to_loan = books.to("loan");
		books.edit("typed", |row| row.payee = Some(to_loan.clone()));
		assert_eq!(books.row("typed").schedule, None);
		assert_eq!(books.recorded("typed"), recorded.then_some(-1_000));
		change_card(&mut books, "g", "fun", true);
		let was = ["fun", GIFT, "taxes", "bank-fees"].map(|id| (id, books.budgeted(MARCH, id)));
		let before = books.data().clone();
		books.write(|data| {
			let rule = &data.schedules[&ScheduleId::new("loan")].rule;
			rules::apply(data, rules::Source::Saved(rule), &[txn("typed")], 3_000.0)
		});
		let record = |amount: i64| recorded.then_some(amount);
		assert_eq!(
			lines_of(&books, "typed"),
			[
				line_of("bank-fees", -60, record(-60)),
				line_of("taxes", -940, record(-940))
			]
		);
		let moves = |id: &str| match id {
			"bank-fees" if recorded => 60,
			"taxes" if recorded => -60,
			_ => 0,
		};
		for (id, budgeted) in was {
			assert_eq!(books.budgeted(MARCH, id), budgeted + moves(id), "{id}");
		}
		for record in books.data().card_moves.values() {
			assert_eq!(record.envelope, cat(GIFT));
		}
		books.check_undo(&before);
	}
}

/// What To Budget added is an ordinary move: deleting leaves it, Undo doesn't.
#[test]
fn deleting_a_loan_payment_gives_back_what_was_recorded() {
	let mut books = with_dates_waiting("bank-fees");
	books.move_budget(MARCH, 3_500, GIFT, "groceries");
	let before = books.data().clone();
	let (gift, taxes, fees, to_budget) = (
		books.budgeted(MARCH, GIFT),
		books.budgeted(MARCH, "taxes"),
		books.budgeted(MARCH, "bank-fees"),
		books.to_budget(MARCH),
	);
	let paid = books.pay("loan", 1_000, "2027-03-15", ThatsAll, true);
	assert_eq!(
		lines_of(&books, paid.as_str()),
		[
			line_of("bank-fees", -60, Some(-60)),
			line_of("taxes", -940, Some(-440))
		]
	);
	assert_eq!(books.budgeted(MARCH, "taxes"), taxes + 940);
	assert_eq!(books.to_budget(MARCH), to_budget - 500);

	books.delete(paid.as_str());
	assert_eq!(books.budgeted(MARCH, GIFT), gift);
	assert_eq!(books.budgeted(MARCH, "bank-fees"), fees);
	assert_eq!(books.budgeted(MARCH, "taxes"), taxes + 500);
	assert_eq!(books.to_budget(MARCH), to_budget - 500);

	books.session.undo().unwrap();
	books.session.undo().unwrap();
	assert_eq!(books.data().budget_cells, before.budget_cells);
	assert_eq!(books.to_budget(MARCH), to_budget);
}

/// LN-5.10 divides the row after it's typed, and GC-2 runs on what that leaves.
#[test]
fn a_loan_row_its_rule_links_moves_each_lines_own_budget() {
	let mut books = with_dates_waiting("bank-fees");
	let before = books.data().clone();
	let (card, gift) = (books.balance("g"), books.available(MARCH, GIFT));
	let budgeted = |books: &Books| {
		[GIFT, "taxes", "bank-fees"].map(|envelope| books.budgeted(MARCH, envelope))
	};
	let was = budgeted(&books);
	let typed = whole_payment(&books);
	let entry = move |data: &veritas_domain::BudgetData| {
		let book = veritas_rules::RuleBook::new(data);
		Ok(transactions::add(data, &typed, &book, 2_000.0)?.rows)
	};
	let (_, previewed) = books
		.session
		.on_a_copy(&entry, day(TODAY), |data, _, classification| {
			Ok(what_a_person_sees(data, classification))
		})
		.unwrap();
	books.write(entry);
	let saved = books
		.session
		.with_classification(|data, classification| Ok(what_a_person_sees(data, classification)))
		.unwrap();
	assert_eq!(previewed.unwrap(), saved, "the preview is what gets saved");

	let paid = transactions::children(books.data(), &txn("typed"));
	let parts: Vec<(&str, i64)> = paid
		.iter()
		.map(|line| {
			(
				line.category.as_ref().unwrap().as_str(),
				-line.amount.minor(),
			)
		})
		.collect();
	let [("bank-fees", interest), ("taxes", principal)] = parts[..] else {
		panic!("divided: {parts:?}");
	};
	assert!(interest > 0 && principal > 0 && interest + principal == 1_000);
	assert!(
		books.recorded_once(&txn("typed")),
		"one record for each line"
	);
	assert_eq!(
		budgeted(&books),
		[was[0] - 1_000, was[1] + principal, was[2] + interest]
	);
	assert_eq!(books.balance("g"), card - 1_000);
	assert_eq!(books.available(MARCH, GIFT), gift - 1_000);
	books.check_undo(&before);

	books.delete("typed");
	assert_eq!(books.balance("g"), card);
	assert_eq!(books.available(MARCH, GIFT), gift);
	assert_eq!(budgeted(&books), was, "every envelope is as it was");
}

/// The Wallet's own dialog writes what typing the same row writes.
#[test]
fn a_loan_payment_recorded_as_a_purchase_is_divided_too() {
	for paid_elsewhere in [None, Some(300)] {
		let mut books = with_dates_waiting("bank-fees");
		let mut typed = with_dates_waiting("bank-fees");
		typed.save(whole_payment(&typed));
		let before = books.data().clone();
		let rest = paid_elsewhere.map(|amount| PaidAnotherWay {
			id: txn("elsewhere"),
			account: books.acct(CHK),
			amount: cents(amount),
		});
		let purchase = Purchase {
			id: txn("typed"),
			amount: cents(1_000 + paid_elsewhere.unwrap_or(0)),
			date: day("2027-03-15"),
			payee: Some(CardPayee::Existing(books.to("loan"))),
			category: Some(cat("taxes")),
			notes: None,
			rest,
		};
		books.run(WalletCommand::RecordPurchase {
			card: card("g"),
			purchase,
		});
		assert_eq!(lines_of(&books, "typed"), lines_of(&typed, "typed"));
		assert_eq!(
			lines_of(&books, "typed"),
			[
				line_of("bank-fees", -60, Some(-60)),
				line_of("taxes", -940, Some(-940))
			]
		);
		assert_eq!(books.next_due("loan"), typed.next_due("loan"));
		assert_eq!(books.next_due("loan").unwrap().0, "2027-03-15");
		assert_eq!(books.available(MARCH, GIFT), 3_000);
		assert_eq!(books.balance("g"), 3_000);
		let owed = typed.balance("loan") + paid_elsewhere.unwrap_or(0);
		assert_eq!(books.balance("loan"), owed);
		books.check_undo(&before);
	}
}

fn reload_bill(books: &mut Books, from: &AccountId) {
	let reload = Bill {
		payee: Some(books.to("g")),
		category: None,
		..club(from, 2_000, repeating("2027-03-10", Frequency::Monthly))
	};
	books.bill("reload", "2027-03-01", reload, &[]);
}

fn bought(from: &AccountId, fee: Option<i64>) -> LoadSource {
	LoadSource::Bought {
		paid_from: from.clone(),
		fee: fee.map(|fee| (cents(fee), cat("bank-fees"))),
		budget_from: None,
	}
}

fn add_money(books: &Books, source: LoadSource) -> WalletCommand {
	WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load: books.load(2_000, "2027-03-10", source),
	}
}

/// With a fee the row is a split, which the bill's rule doesn't match, typed
/// or not.
#[test]
fn money_added_to_a_card_pays_the_bill_that_reloads_it() {
	for (from, fee, next) in [
		(CHK, None, "2027-04-10"),
		("h", None, "2027-04-10"),
		(CHK, Some(150), "2027-03-10"),
	] {
		let mut books = with_card(CardKind::Gift, GIFT);
		books.gift("h", 5_000, "2027-03-01");
		let account = books.acct(from);
		reload_bill(&mut books, &account);
		let before = books.data().clone();
		let command = add_money(&books, bought(&account, fee));
		books.run(command);
		assert_eq!(books.balance("g"), 7_000);
		assert_eq!(
			books.available(MARCH, GIFT),
			books.balance("g") + books.balance("h")
		);
		assert_eq!(
			books.next_due("reload").unwrap().0,
			next,
			"from {from}, fee {fee:?}"
		);
		books.check_undo(&before);
	}
}

#[test]
fn income_added_to_a_card_pays_the_paycheck_it_matches() {
	let mut books = with_card(CardKind::Gift, GIFT);
	let paycheck = Bill {
		category: Some(cat("pay")),
		..club(
			&books.acct("g"),
			-2_000,
			repeating("2027-03-10", Frequency::Monthly),
		)
	};
	books.bill("paycheck", "2027-03-01", paycheck, &[]);
	assert_eq!(books.next_due("paycheck").unwrap().0, "2027-03-10");
	let before = books.data().clone();
	let source = LoadSource::Income {
		category: cat("presents"),
	};
	let command = add_money(&books, source);
	books.run(command);
	assert_eq!(books.next_due("paycheck").unwrap().0, "2027-04-10");
	assert_eq!(books.row("load").category, Some(cat("presents")));
	assert_eq!(books.balance("g"), 7_000);
	assert_eq!(books.available(MARCH, GIFT), 7_000);
	books.check_undo(&before);
}

/// A rule that deletes what it matches would leave nothing to save.
#[test]
fn a_row_a_rule_would_delete_is_refused_and_nothing_is_written() {
	let mut books = with_card(CardKind::Gift, GIFT);
	books.run(WalletCommand::AddCard(NewCard {
		id: card("ferry"),
		name: "Ferry".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: CardEnvelope::Existing(cat("transit")),
		},
	}));
	rule(
		&mut books,
		"deletes",
		r#"[{"op":"is","field":"cleared","value":false,"type":"boolean"}]"#,
		r#"[{"op":"delete-transaction","field":null,"value":null}]"#,
	);
	let chk = books.acct(CHK);
	let income = LoadSource::Income {
		category: cat("presents"),
	};
	let commands = [
		add_money(&books, bought(&chk, None)),
		add_money(&books, bought(&chk, Some(150))),
		add_money(&books, income),
		WalletCommand::RecordPurchase {
			card: card("g"),
			purchase: Purchase {
				id: txn("lunch"),
				amount: cents(600),
				date: day("2027-03-10"),
				payee: None,
				category: Some(cat("dining")),
				notes: None,
				rest: None,
			},
		},
		WalletCommand::Reload {
			card: card("ferry"),
			reload: CountedReload {
				id: txn("reload"),
				amount: cents(600),
				date: day("2027-03-10"),
				paid_from: chk.clone(),
				category: None,
				payee: None,
				notes: None,
			},
		},
		WalletCommand::AddCard(NewCard {
			id: card("new"),
			name: "New".to_owned(),
			look: look(),
			expiry: None,
			body: NewCardBody::StoredValue {
				kind: CardKind::Gift,
				load: Some(books.load(2_000, "2027-03-10", bought(&chk, None))),
				envelope: CardEnvelope::Existing(cat(GIFT)),
				follows_purchases: true,
			},
		}),
	];
	let before = books.data().clone();
	for command in commands {
		let refused = books.try_run(command.clone()).unwrap_err().to_string();
		assert!(refused.contains("rules deletes"), "{command:?}: {refused}");
		assert!(*books.data() == before, "{command:?}");
	}
	let kept = LoadSource::Rewards { category: None };
	let command = add_money(&books, kept);
	books.run(command);
	assert_eq!(books.balance("g"), 7_000, "a source that runs no rules");
}

/// The preview tells what reaches the card from what is filed elsewhere.
#[test]
fn a_preview_says_which_part_of_a_load_a_rule_keeps_off_the_card() {
	let mut books = with_card(CardKind::Gift, GIFT);
	let chk = books.acct(CHK);
	books.write(|_| {
		let id = PayeeId::new("shop");
		Ok(vec![
			Row::Payee(Payee {
				id: id.clone(),
				name: "Shop".to_owned(),
				transfer_account: None,
				favorite: false,
				learn_categories: true,
				tombstone: false,
			}),
			Row::PayeeMapping(PayeeMapping {
				from: id.clone(),
				to: id,
			}),
		])
	});
	let lines = |second: &str| {
		format!(
			r#"[
				{{"op":"set-split-amount","value":-500,"options":{{"splitIndex":1,"method":"fixed-amount"}}}},
				{{"op":"set","field":"payee","value":"shop","type":"id","options":{{"splitIndex":1}}}},
				{{"op":"set","field":"category","value":"dining","type":"id","options":{{"splitIndex":1}}}},
				{{"op":"set-split-amount","value":null,"options":{{"splitIndex":2,"method":"remainder"}}}},
				{{"op":"set","field":"payee","value":"{second}","type":"id","options":{{"splitIndex":2}}}}
			]"#
		)
	};
	let to_g = books.to("g").to_string();
	let on_checking = r#"[{"op":"is","field":"account","value":"chk","type":"id"}]"#;
	let written = |books: &mut Books| {
		let command = add_money(books, bought(&chk, None));
		let today = books.session.today();
		let preview = books.session.card_preview(&command, today).unwrap();
		let mut rows: Vec<_> = preview
			.written
			.into_iter()
			.map(|row| {
				let filed: Vec<String> = row
					.filed
					.iter()
					.map(|id| id.as_ref().map_or("none".to_owned(), ToString::to_string))
					.collect();
				let moved: Vec<String> = row
					.moved_to
					.iter()
					.map(|(account, amount)| {
						let account = if *account == chk { CHK } else { "g" };
						format!("{} to {account}", amount.minor())
					})
					.collect();
				let filed = format!("{} in [{}]", row.filed_amount.minor(), filed.join(", "));
				(row.amount.minor(), format!("{filed}, {}", moved.join(", ")))
			})
			.collect();
		rows.sort();
		rows
	};
	let row = |amount: i64, filed: &str| (amount, filed.to_owned());
	assert_eq!(
		written(&mut books),
		[
			row(-2_000, "0 in [], 2000 to g"),
			row(2_000, "0 in [], -2000 to chk")
		]
	);
	rule(&mut books, "splits", on_checking, &lines(&to_g));
	assert_eq!(
		written(&mut books),
		[
			row(-2_000, "-500 in [dining], 1500 to g"),
			row(1_500, "0 in [], -1500 to chk")
		]
	);
	rule(&mut books, "splits", on_checking, &lines("shop"));
	assert_eq!(
		written(&mut books),
		[row(-2_000, "-2000 in [dining, none], ")]
	);
}

/// GC-X49, with the loan's figures that give its interest.
#[test]
fn gc_x49_a_loan_payment_split_after_it_is_written() {
	let mut books = household(TODAY);
	books.gift("j", 14_000, "2027-01-02");
	with_loan_owing(&mut books, 590_846, 600);
	let bill = Bill {
		payee: Some(books.to("loan")),
		category: Some(cat("taxes")),
		..club(
			&books.acct("j"),
			4_000,
			repeating("2027-01-10", Frequency::Monthly),
		)
	};
	books.bill("loan", "2027-01-01", bill, &[]);
	let mut request = books.request("loan", 4_000, "2027-01-10", ThatsAll);
	let id = ScheduleId::new("loan");
	let mut lines = bills::preview_pay(
		books.data(),
		&veritas_rules::LinkedRows::new(books.data()),
		&id,
		&request,
		day(TODAY),
	)
	.unwrap()
	.lines;
	for line in lines.iter_mut().filter(|line| line.part.is_some()) {
		line.category = Some(cat("bank-fees"));
	}
	request.lines = Some(lines);
	books.write(move |data| bills::pay_bill(data, &id, &request, false, day(TODAY), 1_000.0));
	assert_eq!(books.balance("loan"), -589_800);
	assert_eq!(
		(books.balance("j"), books.available("2027-02", GIFT)),
		(10_000, 10_000)
	);
	assert_eq!(books.next_due("loan").unwrap().0, "2027-02-10");

	let was = [GIFT, "taxes", "bank-fees"].map(|id| books.available("2027-02", id));
	let before = books.data().clone();
	let mut typed = draft(&books.acct("j"), "2027-02-10", -4_000, Some("taxes"));
	typed.id = Some(txn("typed"));
	typed.payee = Some(books.to("loan"));
	books.save(typed);
	assert_eq!(
		lines_of(&books, "typed"),
		[
			line_of("bank-fees", -2_949, Some(-2_949)),
			line_of("taxes", -1_051, Some(-1_051))
		]
	);
	assert_eq!(books.recorded("typed"), None);
	assert_eq!(
		(books.balance("j"), books.available("2027-02", GIFT)),
		(6_000, 6_000)
	);
	assert_eq!(books.next_due("loan").unwrap().0, "2027-03-10");
	books.check_undo(&before);
	books.delete("typed");
	let envelopes = [GIFT, "taxes", "bank-fees"];
	assert_eq!(envelopes.map(|id| books.available("2027-02", id)), was);
	assert_eq!(books.balance("j"), 10_000);
}

/// GC-2.8 moves what is left on the card, and no record. A later change to the
/// divided payment then nets into the card's envelope now (GC-2.6).
#[test]
fn a_divided_payment_changed_after_its_card_changed_envelopes() {
	let mut books = with_dates_waiting("bank-fees");
	books.save(whole_payment(&books));
	let lines = lines_of(&books, "typed");
	let before = books.data().clone();
	change_card(&mut books, "g", "fun", true);
	let held = |books: &Books| [GIFT, "fun"].map(|envelope| books.available(MARCH, envelope));
	assert_eq!(held(&books), [0, 3_000]);
	assert_eq!(lines_of(&books, "typed"), lines);
	books.check_undo(&before);

	let budgeted =
		|books: &Books| ["taxes", "bank-fees"].map(|envelope| books.budgeted(MARCH, envelope));
	let was = budgeted(&books);
	let before = books.data().clone();
	books.edit("typed", |row| {
		row.amount = cents(-600);
		for line in &mut row.splits {
			if line.amount == cents(-940) {
				line.amount = cents(-540);
			}
		}
	});
	assert_eq!(
		lines_of(&books, "typed"),
		[
			line_of("bank-fees", -60, Some(-60)),
			line_of("taxes", -540, Some(-540))
		]
	);
	for line in transactions::children(books.data(), &txn("typed")) {
		assert_eq!(books.data().card_moves[&line.id].envelope, cat(GIFT));
	}
	assert_eq!(budgeted(&books), [was[0] - 400, was[1]]);
	assert_eq!(held(&books), [0, 3_400]);
	assert_eq!(books.balance("g"), 3_400);
	assert_eq!(
		books.next_due("loan"),
		Some(("2027-03-08".to_owned(), 400)),
		"the date it paid waits for what it no longer covers"
	);
	books.check_undo(&before);

	let before = books.data().clone();
	books.delete("typed");
	assert_eq!(budgeted(&books), [was[0] - 940, was[1] - 60]);
	assert_eq!(held(&books), [0, 4_000]);
	books.check_undo(&before);
}

#[test]
fn recording_a_loan_payment_from_a_card_budgets_its_principal_once() {
	let whole = vec!["gift-cards > taxes 1700", "gift-cards > bank-fees 300"];
	let part = vec!["gift-cards > taxes 1100", "gift-cards > bank-fees 0"];
	for (held, given, funded) in [(5_000, whole, 0), (1_100, part, 600)] {
		let mut books = with_card(CardKind::Gift, GIFT);
		with_loan(&mut books);
		if held < 5_000 {
			books.move_budget(MARCH, 5_000 - held, GIFT, "groceries");
		}
		let draft = PaymentDraft {
			id: None,
			from: books.acct("g"),
			loan: AccountId::new("loan"),
			date: day("2027-03-10"),
			parts: Parts {
				total: cents(2_000),
				interest: cents(300),
				escrow: cents(0),
				fees: cents(0),
			},
			principal_category: cat("taxes"),
			interest_category: Some(CategoryId::new("bank-fees")),
			escrow_category: None,
			fees_category: None,
			notes: None,
			cleared: true,
			fund_principal: true,
			sides: veritas_rules::Sides::new(),
		};
		let preview = loans::payment_preview(books.data(), &draft, day(TODAY)).unwrap();
		assert_eq!(preview.principal_funding_asked, cents(funded));
		assert_eq!(preview.principal_funding, cents(funded));
		let before = books.data().clone();
		let to_budget = books.to_budget(MARCH);
		books.write(move |data| {
			let book = veritas_rules::RuleBook::new(data);
			loans::record_payment(data, &draft, &book, day(TODAY), 1_000.0).map(|(rows, _)| rows)
		});
		assert_eq!(books.moved(), given);
		assert_eq!(books.budgeted(MARCH, "taxes"), 1_700, "once");
		assert_eq!(books.to_budget(MARCH), to_budget - funded);
		books.check_undo(&before);
	}
}

#[test]
fn what_a_card_gives_an_ordinary_line_is_not_taken_off_the_principal() {
	let mut books = with_card(CardKind::Gift, GIFT);
	with_loan(&mut books);
	books.move_budget(MARCH, 4_000, GIFT, "groceries");
	let account = books.acct("g");
	let bill = club(&account, 2_000, repeating("2027-03-10", Frequency::Monthly));
	let to_loan = BillLine {
		payee: Some(books.to("loan")),
		..line(None, "taxes")
	};
	books.bill(
		"loan",
		"2027-03-01",
		bill,
		&[line(Some(500), "taxes"), to_loan],
	);
	let id = ScheduleId::new("loan");
	let mut request = books.request("loan", 2_000, "2027-03-10", ThatsAll);
	let preview = bills::preview_pay(
		books.data(),
		&veritas_rules::LinkedRows::new(books.data()),
		&id,
		&request,
		day(TODAY),
	)
	.unwrap();
	let mut lines = preview.lines;
	for line in lines.iter_mut().filter(|line| line.part.is_some()) {
		line.category = Some(CategoryId::new("bank-fees"));
	}
	request.lines = Some(lines);
	let offer = &bills::preview_pay(
		books.data(),
		&veritas_rules::LinkedRows::new(books.data()),
		&id,
		&request,
		day(TODAY),
	)
	.unwrap()
	.funding[0];
	assert_eq!((offer.asked, offer.budgeted), (cents(1_000), cents(1_000)));
	let before = books.data().clone();
	books.write(move |data| bills::pay_bill(data, &id, &request, true, day(TODAY), 1_000.0));
	assert_eq!(
		books.moved(),
		[
			"gift-cards > taxes 500",
			"gift-cards > bank-fees 300",
			"gift-cards > taxes 200",
		]
	);
	assert_eq!(books.available(MARCH, "taxes"), 0);
	books.check_undo(&before);
}

#[test]
fn principal_filed_in_the_cards_own_envelope_is_budgeted_only_past_what_it_holds() {
	for follows in [true, false] {
		// Following also takes the 300 of interest out of the envelope first.
		let short = if follows { 900 } else { 600 };
		for (envelope_holds, card_holds, funded) in [
			(5_000, 5_000, 0),
			(1_100, 5_000, short),
			(5_000, 1_500, 500),
		] {
			let mut books = household(TODAY);
			let load = Load::already_had(cents(card_holds), day("2027-03-01"));
			let envelope = CardEnvelope::Existing(cat("taxes"));
			books.loaded(CardKind::Gift, "g", load, envelope, follows);
			with_loan(&mut books);
			let held = books.available(MARCH, "taxes");
			books.move_budget(MARCH, held - envelope_holds, "taxes", "groceries");
			let account = books.acct("g");
			let bill = Bill {
				payee: Some(books.to("loan")),
				category: Some(cat("taxes")),
				..club(&account, 2_000, repeating("2027-03-10", Frequency::Monthly))
			};
			books.bill("loan", "2027-03-01", bill, &[]);
			let id = ScheduleId::new("loan");
			let mut request = books.request("loan", 2_000, "2027-03-10", ThatsAll);
			let preview = |books: &Books, request: &PayRequest| {
				bills::preview_pay(
					books.data(),
					&veritas_rules::LinkedRows::new(books.data()),
					&ScheduleId::new("loan"),
					request,
					day(TODAY),
				)
				.unwrap()
			};
			let mut lines = preview(&books, &request).lines;
			for line in &mut lines {
				line.category = Some(match line.part {
					Some(_) => CategoryId::new("bank-fees"),
					None => cat("taxes"),
				});
			}
			request.lines = Some(lines);
			let offered: Vec<i64> = preview(&books, &request)
				.funding
				.iter()
				.map(|offer| offer.asked.minor())
				.collect();
			let expected: Vec<i64> = (funded > 0).then_some(funded).into_iter().collect();
			let case = (follows, envelope_holds, card_holds);
			assert_eq!(offered, expected, "{case:?}");
			let to_budget = books.to_budget(MARCH);
			let before = books.data().clone();
			books
				.write(move |data| bills::pay_bill(data, &id, &request, true, day(TODAY), 1_000.0));
			assert_eq!(books.to_budget(MARCH), to_budget - funded, "{case:?}");
			books.check_undo(&before);
		}
	}
}

#[test]
fn an_envelope_overspent_later_gives_the_principal_nothing() {
	let mut books = household(TODAY);
	let load = Load::already_had(cents(5_000), day("2027-02-01"));
	let envelope = CardEnvelope::Existing(cat("taxes"));
	books.loaded(CardKind::Gift, "g", load, envelope, true);
	with_loan(&mut books);
	let held = books.available("2027-02", "taxes");
	books.move_budget("2027-02", held - 500, "taxes", "groceries");
	let spent = books.available(MARCH, "taxes") + 100;
	books.enter(CHK, "later", "2027-03-15", -spent, Some("taxes"));
	let bill = Bill {
		payee: Some(books.to("loan")),
		category: Some(cat("taxes")),
		..club(
			&books.acct("g"),
			2_000,
			repeating("2027-02-10", Frequency::Monthly),
		)
	};
	books.bill("loan", "2027-02-01", bill, &[]);
	let request = books.request("loan", 2_000, "2027-02-10", ThatsAll);
	let id = ScheduleId::new("loan");
	let preview = bills::preview_pay(
		books.data(),
		&veritas_rules::LinkedRows::new(books.data()),
		&id,
		&request,
		day(TODAY),
	)
	.unwrap();
	let principal = preview.lines.iter().find(|line| line.part.is_none());
	let asked: Vec<Money> = preview.funding.iter().map(|offer| offer.asked).collect();
	assert_eq!(asked, [principal.unwrap().amount.checked_neg().unwrap()]);
}

#[test]
fn a_card_that_follows_nothing_leaves_a_part_to_its_envelope() {
	let mut books = household(TODAY);
	let load = Load::already_had(cents(5_000), day("2027-03-01"));
	let envelope = CardEnvelope::Existing(cat(GIFT));
	books.loaded(CardKind::Gift, "g", load, envelope, false);
	let account = books.acct("g");
	let date = repeating("2027-03-10", Frequency::Monthly);
	books.bill("club", "2027-03-01", club(&account, 3_000, date), &[]);
	let request = books.request("club", 1_000, "2027-03-10", StillDue);
	books.write(move |data| {
		let id = ScheduleId::new("club");
		bills::pay_bill(data, &id, &request, false, day(TODAY), 1_000.0)
	});
	assert!(books.moved().is_empty());
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.available(MARCH, "dining"), 19_000);
	assert_eq!(
		books.next_due("club"),
		Some(("2027-03-10".to_owned(), 2_000))
	);
}
