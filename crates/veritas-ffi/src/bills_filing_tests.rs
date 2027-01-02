//! docs/finance/bills.md BL-7 and BL-8, rule by rule and example by example.

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Filing, LiveRows, Money, RuleId, ScheduleId,
};
use veritas_rules::{BillAmount as Amount, BillDate as When, Frequency, LinkedRows};
use veritas_session::filing::{BillIconChoice, file_schedule, set_bill_icon};
use veritas_session::writes::applied;

use crate::bills::{BillFiling, BillFinish, BillSummary, bills};
use crate::bills_calendar::{BillsCalendar, CalendarState, calendar};
use crate::bills_page::tests::{Book, day, every, exact, figure, monthly, one, without_amount};
use crate::bills_page::{AutomationsOverview, BillFlow, ScheduledPaid};

const TODAY: &str = "2026-12-24";

fn once(date: &str) -> When {
	When::Once(day(date))
}

// RC-8.1, RC-8.6.
#[test]
fn the_dashboard_card_counts_scheduled_transactions_when_nothing_else_is_active() {
	let mut book = Book::new();
	for (id, amount, date) in [
		("tires", -4000, "2026-12-21"),
		("permit", -1500, "2026-12-30"),
	] {
		book.bill(
			id,
			"checking",
			Some("power"),
			exact(amount),
			once(date),
			date,
			false,
			None,
		);
	}
	let bills = book.at(TODAY);
	assert!(bills.needs_you.is_empty() && bills.coming_up.is_empty());

	let card = crate::own_cards::bills(&LiveRows::new(&book.data), day(TODAY)).unwrap();
	assert!(!card.empty, "money is due");
	assert_eq!((card.left_to_pay, card.paid), (one(5500), 0));
	assert_eq!(card.missed_count, bills.left_scheduled.missed_count);
	assert_eq!(card.missed_count, 1);
	let next = card.next.unwrap();
	assert_eq!(
		(next.bill_id.as_str(), next.date.as_str(), next.amount),
		("tires", "2026-12-21", one(4000))
	);
	assert_eq!(next.filing, BillFiling::Scheduled);
}

// RC-8.6.
#[test]
fn a_scheduled_transaction_paid_this_month_keeps_the_dashboard_card_from_being_empty() {
	let mut book = Book::new();
	assert!(
		crate::own_cards::bills(&LiveRows::new(&book.data), day(TODAY))
			.unwrap()
			.empty
	);
	book.bill(
		"tires",
		"checking",
		Some("power"),
		exact(-4000),
		once("2026-12-10"),
		"2026-12-10",
		false,
		None,
	);
	book.row(
		"checking",
		"2026-12-10",
		-4000,
		Some("tires"),
		Some("power"),
	);
	end(&mut book, "tires", false);
	assert!(book.at(TODAY).paid_cards.is_empty());

	let card = crate::own_cards::bills(&LiveRows::new(&book.data), day(TODAY)).unwrap();
	assert_eq!((card.paid, card.missed_count), (4000, 0));
	assert!(card.next.is_none() && !card.empty);
}

// RC-8.6.
#[test]
fn a_bill_with_no_next_date_keeps_the_dashboard_card_from_being_empty() {
	for (id, amount, filing, counts) in [
		("gym", -4000, None, true),
		("tires", -4000, Some(Filing::Scheduled), true),
		("pay", 9000, None, false),
	] {
		let mut book = Book::new();
		book.bill(
			id,
			"checking",
			Some("power"),
			exact(amount),
			monthly("2026-12-05"),
			"2026-12-05",
			false,
			None,
		);
		if let Some(filing) = filing {
			file(&mut book, id, filing);
		}
		book.data
			.schedules
			.get_mut(&ScheduleId::new(id))
			.unwrap()
			.next_date = None;
		let undated = [book.at(TODAY).undated, page(&book).undated].concat();
		assert_eq!(ids(&undated, |bill| &bill.id), [id]);

		let card = crate::own_cards::bills(&LiveRows::new(&book.data), day(TODAY)).unwrap();
		assert!(card.next.is_none());
		assert_eq!(!card.empty, counts, "{id}");
	}
}

fn filed(data: &BudgetData, id: &str) -> BillFiling {
	summary(data, id).filing
}

fn summary(data: &BudgetData, id: &str) -> BillSummary {
	crate::bills::summary(
		data,
		&LinkedRows::new(data),
		&ScheduleId::new(id),
		day(TODAY),
	)
	.unwrap()
}

fn page(book: &Book) -> AutomationsOverview {
	book.scheduled_at(TODAY)
}

fn file(book: &mut Book, id: &str, filing: Filing) {
	let rows = file_schedule(&book.data, &ScheduleId::new(id), filing, day(TODAY)).unwrap();
	book.data = applied(&book.data, &rows);
}

fn stored(book: &Book, id: &str) -> Option<Filing> {
	book.data
		.schedule_meta
		.get(&ScheduleId::new(id))
		.and_then(|meta| meta.filed_as)
}

fn end(book: &mut Book, id: &str, paused: bool) {
	let id = ScheduleId::new(id);
	book.data.schedules.get_mut(&id).unwrap().completed = true;
	book.data.schedule_meta.entry(id).or_default().paused = paused;
}

fn ids<T>(items: &[T], id: impl Fn(&T) -> &String) -> Vec<String> {
	items.iter().map(|item| id(item).clone()).collect()
}

struct Plan<'a> {
	id: &'a str,
	account: &'a str,
	payee: &'a str,
	amount: i64,
	date: When,
	next: &'a str,
	posts: bool,
	category: Option<&'a str>,
}

fn add(book: &mut Book, plan: Plan<'_>) {
	book.bill(
		plan.id,
		plan.account,
		Some(plan.payee),
		exact(plan.amount),
		plan.date,
		plan.next,
		plan.posts,
		plan.category,
	);
}

fn simple(book: &mut Book, id: &str, payee: &str, amount: i64, date: When, next: &str) {
	add(
		book,
		Plan {
			id,
			account: "checking",
			payee,
			amount,
			date,
			next,
			posts: false,
			category: None,
		},
	);
}

// docs/export-audit.md 6.2: an export names the places these pages list things.
#[test]
fn a_csv_export_names_each_place_a_schedule_is_filed() {
	let left_out = |book: &Book| {
		let options = crate::imports::options_on(&book.data, day(TODAY)).unwrap();
		crate::imports::exported(&veritas_providers::CsvExport, &book.data, &options)
			.unwrap()
			.losses
			.concat()
	};
	let mut book = Book::new();
	simple(
		&mut book,
		"rent",
		"landlord",
		-165_000,
		monthly("2026-01-28"),
		"2026-12-28",
	);
	let line = left_out(&book);
	assert!(
		line.contains("bills") && !line.contains("paychecks"),
		"{line}"
	);
	assert!(!line.contains("scheduled transactions"), "{line}");

	file(&mut book, "rent", Filing::Scheduled);
	let line = left_out(&book);
	assert!(line.contains("scheduled transactions"), "{line}");
	assert!(!line.contains("bills"), "{line}");

	simple(
		&mut book,
		"pay",
		"landlord",
		300_000,
		monthly("2026-01-28"),
		"2026-12-28",
	);
	let line = left_out(&book);
	assert!(
		line.contains("paychecks, scheduled transactions")
			|| line.contains("paychecks and scheduled transactions"),
		"{line}"
	);
}

// docs/export-audit.md 6.1: only Actual posts a transfer into a shut account.
#[test]
fn an_actual_export_says_which_transfers_only_actual_will_post() {
	let mut book = Book::new();
	add(
		&mut book,
		Plan {
			id: "save",
			account: "checking",
			payee: "to-savings",
			amount: -20_000,
			date: monthly("2026-01-28"),
			next: "2026-12-28",
			posts: true,
			category: None,
		},
	);
	let posts_to = |book: &Book| {
		let outside = crate::imports::outside_the_budget(&book.data, false, day(TODAY));
		(
			outside.actual_posts_to_closed,
			outside.actual_posts_to_deleted,
		)
	};
	assert_eq!(posts_to(&book), (false, false));

	let savings = AccountId::new("savings");
	book.data.accounts.get_mut(&savings).unwrap().closed = true;
	assert_eq!(posts_to(&book), (true, false));

	book.data.accounts.get_mut(&savings).unwrap().tombstone = true;
	assert_eq!(posts_to(&book), (false, true));
}

// BL-7 example 1, and rule 2's auto-post.
#[test]
fn bl_7_1_the_default_filing_table() {
	let mut book = Book::new();
	let next = "2026-12-28";
	let cases = [
		(
			"rent",
			"checking",
			"landlord",
			-165_000,
			true,
			false,
			None,
			BillFiling::Bill,
		),
		(
			"streaming",
			"checking",
			"power",
			-1_599,
			true,
			true,
			None,
			BillFiling::Bill,
		),
		(
			"tires",
			"checking",
			"power",
			-48_000,
			false,
			true,
			None,
			BillFiling::Scheduled,
		),
		(
			"dentist",
			"checking",
			"power",
			-20_000,
			false,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"visa-payment",
			"checking",
			"to-visa",
			-41_200,
			true,
			false,
			None,
			BillFiling::Bill,
		),
		(
			"car-loan",
			"checking",
			"to-carloan",
			-35_000,
			true,
			false,
			None,
			BillFiling::Bill,
		),
		(
			"savings-in",
			"savings",
			"to-checking",
			5_000,
			true,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"savings-out",
			"checking",
			"to-savings",
			-5_000,
			true,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"paycheck",
			"checking",
			"employer",
			240_000,
			true,
			false,
			None,
			BillFiling::Paycheck,
		),
		(
			"refund",
			"checking",
			"employer",
			62_000,
			false,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"drawdown",
			"checking",
			"to-brokerage",
			100_000,
			true,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"pension",
			"checking",
			"to-brokerage",
			100_000,
			true,
			false,
			Some("wages"),
			BillFiling::Paycheck,
		),
		(
			"interest",
			"carloan",
			"power",
			-800,
			true,
			false,
			None,
			BillFiling::Scheduled,
		),
		(
			"visa-from-visa",
			"visa",
			"to-checking",
			41_200,
			true,
			false,
			None,
			BillFiling::Bill,
		),
	];
	for (id, account, payee, amount, repeats, posts, category, _) in cases {
		add(
			&mut book,
			Plan {
				id,
				account,
				payee,
				amount,
				date: if repeats { monthly(next) } else { once(next) },
				next,
				posts,
				category,
			},
		);
	}
	for (id, .., expected) in cases {
		assert_eq!(filed(&book.data, id), expected, "{id}");
		assert_eq!(stored(&book, id), None, "{id}: the default is never stored");
	}
	assert_eq!(summary(&book.data, "drawdown").flow, BillFlow::Move);
	assert_eq!(summary(&book.data, "pension").flow, BillFlow::In);
}

// BL-7's definitions and rule 1 row 5.
#[test]
fn bl_7_1_an_unreadable_date_repeats_and_a_missing_receiver_is_not_a_debt() {
	let mut book = Book::new();
	book.monthly("odd", exact(-5_000), "2026-12-28");
	let rule = book.data.rules.get_mut(&RuleId::new("rule-odd")).unwrap();
	let mut conditions: Vec<serde_json::Value> =
		serde_json::from_str(&rule.conditions_json).unwrap();
	for condition in &mut conditions {
		if condition["field"] == "date" {
			condition["value"] = serde_json::json!("not a date");
		}
	}
	rule.conditions_json = serde_json::to_string(&conditions).unwrap();
	assert_eq!(filed(&book.data, "odd"), BillFiling::Bill);

	simple(
		&mut book,
		"gone",
		"to-carloan",
		-35_000,
		monthly("2026-12-28"),
		"2026-12-28",
	);
	book.data
		.accounts
		.get_mut(&AccountId::new("carloan"))
		.unwrap()
		.tombstone = true;
	assert_eq!(filed(&book.data, "gone"), BillFiling::Scheduled);

	book.monthly("ruleless", exact(-5_000), "2026-12-28");
	book.data.rules.remove(&RuleId::new("rule-ruleless"));
	let ruleless = summary(&book.data, "ruleless");
	assert_eq!(ruleless.filing, BillFiling::Bill);
	assert_eq!(ruleless.allowed_filings, [BillFiling::Bill]);
}

/// BL-7 example 2's book.
fn example_2() -> Book {
	let mut book = Book::new();
	book.monthly("rent", exact(-165_000), "2026-12-28");
	simple(
		&mut book,
		"tires",
		"power",
		-48_000,
		once("2026-12-30"),
		"2026-12-30",
	);
	add(
		&mut book,
		Plan {
			id: "save",
			account: "savings",
			payee: "to-checking",
			amount: 5_000,
			date: every("2026-12-25", Frequency::Weekly),
			next: "2026-12-25",
			posts: false,
			category: None,
		},
	);
	simple(
		&mut book,
		"paycheck",
		"employer",
		240_000,
		monthly("2026-12-31"),
		"2026-12-31",
	);
	simple(
		&mut book,
		"refund",
		"employer",
		62_000,
		once("2026-12-29"),
		"2026-12-29",
	);
	book
}

// BL-7 example 2, and rules 8, 9, 10 and 11.
#[test]
fn bl_7_2_a_one_time_item_counts_and_the_scheduled_part_closes_the_gap() {
	let book = example_2();
	let bills_page = book.at(TODAY);
	assert_eq!(bills_page.left_to_pay, one(218_000));
	assert_eq!(bills_page.left_scheduled.figure, one(53_000));
	assert_eq!(bills_page.left_scheduled.count, 2);
	assert_eq!(bills_page.left_scheduled.missed_count, 0);
	assert_eq!(bills_page.coming_in, one(302_000));
	assert_eq!(bills_page.coming_in_scheduled.figure, one(62_000));
	assert_eq!(bills_page.coming_in_scheduled.count, 1);
	assert_eq!(ids(&bills_page.coming_up, |card| &card.bill_id), ["rent"]);
	assert_eq!(
		ids(&bills_page.paychecks, |card| &card.bill_id),
		["paycheck"]
	);
	assert_eq!(bills_page.coming_up[0].amount, one(165_000));
	let automations = page(&book);
	assert_eq!(
		ids(&automations.coming_up, |card| &card.bill_id),
		["save", "refund", "tires"]
	);
	let counts: Vec<bool> = automations
		.coming_up
		.iter()
		.map(|card| card.in_left_to_pay)
		.collect();
	assert_eq!(counts, [true, false, true]);
}

// BL-7 rule 10: dates with no amount are counted as dates, like the rest of the line.
#[test]
fn bl_7_10_a_repeating_item_with_no_amount_counts_each_of_its_dates() {
	let mut book = Book::new();
	simple(
		&mut book,
		"tires",
		"power",
		-4_800,
		once("2026-12-30"),
		"2026-12-30",
	);
	without_amount(&mut book, "sitter", "2026-12-10");
	let rule = book
		.data
		.rules
		.get_mut(&RuleId::new("rule-sitter"))
		.unwrap();
	let mut conditions: Vec<serde_json::Value> =
		serde_json::from_str(&rule.conditions_json).unwrap();
	for condition in &mut conditions {
		if condition["field"] == "date" {
			condition["value"]["frequency"] = serde_json::json!("weekly");
		}
	}
	rule.conditions_json = serde_json::to_string(&conditions).unwrap();
	file(&mut book, "sitter", Filing::Scheduled);
	let part = book.at(TODAY).left_scheduled;
	assert_eq!(part.figure, figure(4_800, 4_800, false, 1));
	assert_eq!((part.count, part.no_amount_dates), (5, 4));
}

// BL-7 rule 11 at both ends of a range, with an amountless item on each page.
#[test]
fn bl_7_11_the_identity_holds_for_ranges_missed_dates_and_no_amount() {
	let mut book = Book::new();
	book.monthly(
		"water",
		Amount::Between(Money::from_minor(-4_000), Money::from_minor(-6_000)),
		"2026-12-28",
	);
	book.bill(
		"repair",
		"checking",
		Some("power"),
		Amount::Between(Money::from_minor(-10_000), Money::from_minor(-30_000)),
		once("2026-12-20"),
		"2026-12-20",
		false,
		None,
	);
	add(
		&mut book,
		Plan {
			id: "cleaner",
			account: "checking",
			payee: "cleaner",
			amount: -8_000,
			date: every("2026-12-03", Frequency::Weekly),
			next: "2026-12-03",
			posts: false,
			category: None,
		},
	);
	without_amount(&mut book, "gym", "2026-12-29");
	without_amount(&mut book, "gift", "2026-12-30");
	file(&mut book, "gift", Filing::Scheduled);

	let found = book.at(TODAY);
	assert_eq!(found.left_to_pay, figure(54_000, 76_000, false, 2));
	assert_eq!(
		found.left_scheduled.figure,
		figure(10_000, 30_000, false, 1)
	);
	assert_eq!(
		(
			found.left_scheduled.count,
			found.left_scheduled.missed_count
		),
		(2, 1)
	);
	assert_eq!(found.left_scheduled.no_amount_dates, 1);
	let cleaner = &found.needs_you[0];
	assert_eq!(cleaner.bill_id, "cleaner");
	let later = cleaner.later_dates.len() as i64 * 8_000;
	let water = &found.coming_up[0];
	assert_eq!(
		cleaner.amount.low + later + water.amount.low + found.left_scheduled.figure.low,
		found.left_to_pay.low
	);
	assert_eq!(
		cleaner.amount.high + later + water.amount.high + found.left_scheduled.figure.high,
		found.left_to_pay.high
	);
	assert_eq!(
		ids(&page(&book).needs_you, |card| &card.bill_id),
		["repair"],
		"rule 13"
	);
}

// BL-7 example 3 and rule 5.
#[test]
fn bl_7_3_filing_moves_the_card_and_no_figure() {
	let mut book = example_2();
	let before = book.at(TODAY);
	let rows = file_schedule(
		&book.data,
		&ScheduleId::new("tires"),
		Filing::Bill,
		day(TODAY),
	)
	.unwrap();
	assert_eq!(rows.len(), 1, "one Veritas row and nothing of Actual's");
	assert!(matches!(rows[0], veritas_domain::Row::ScheduleMeta(_)));
	file(&mut book, "tires", Filing::Bill);
	let after = book.at(TODAY);
	assert_eq!(after.left_to_pay, before.left_to_pay);
	assert_eq!(
		(after.coming_in, after.paid),
		(before.coming_in, before.paid)
	);
	assert_eq!(after.left_scheduled.figure, one(5_000));
	assert_eq!(after.left_scheduled.count, 1);
	assert_eq!(
		ids(&after.coming_up, |card| &card.bill_id),
		["rent", "tires"]
	);
	assert_eq!(stored(&book, "tires"), Some(Filing::Bill));
	file(&mut book, "tires", Filing::Scheduled);
	assert_eq!(
		stored(&book, "tires"),
		None,
		"choosing the default clears it"
	);
	assert!(
		file_schedule(
			&book.data,
			&ScheduleId::new("tires"),
			Filing::Scheduled,
			day(TODAY)
		)
		.unwrap()
		.is_empty()
	);
}

// BL-7 example 4.
#[test]
fn bl_7_4_a_posted_scheduled_transaction_moves_to_paid_and_finished() {
	let mut book = example_2();
	book.row(
		"checking",
		"2026-12-30",
		-48_000,
		Some("tires"),
		Some("power"),
	);
	let found = book.at(TODAY);
	assert_eq!(found.left_to_pay, one(170_000));
	assert_eq!(found.paid, 48_000);
	assert_eq!(
		found.paid_scheduled,
		ScheduledPaid {
			amount: 48_000,
			count: 1
		}
	);
	assert!(found.paid_cards.is_empty(), "its card is on Automations");
	let finished = page(&book).finished;
	assert_eq!(finished.len(), 1);
	assert_eq!(finished[0].finish, Some(BillFinish::Done));
	assert_eq!(
		(finished[0].last_amount, finished[0].last_date.as_deref()),
		(Some(48_000), Some("2026-12-30"))
	);

	file(&mut book, "tires", Filing::Bill);
	let found = book.at(TODAY);
	assert_eq!(found.paid, 48_000);
	assert_eq!(found.paid_scheduled, ScheduledPaid::default());
	assert_eq!(
		found.paid_cards.iter().map(|card| card.amount).sum::<i64>(),
		48_000
	);
	assert_eq!(ids(&found.ended, |bill| &bill.id), ["tires"]);
	assert!(page(&book).finished.is_empty());
}

// BL-7 example 5 and rule 4.
#[test]
fn bl_7_5_a_place_the_direction_forbids_is_refused() {
	let mut book = example_2();
	simple(
		&mut book,
		"drawdown",
		"to-brokerage",
		100_000,
		monthly("2026-12-28"),
		"2026-12-28",
	);
	for (id, refused) in [
		("rent", Filing::Paycheck),
		("paycheck", Filing::Bill),
		("refund", Filing::Bill),
		("drawdown", Filing::Paycheck),
	] {
		assert!(
			matches!(
				file_schedule(&book.data, &ScheduleId::new(id), refused, day(TODAY)),
				Err(CoreError::Invalid(_))
			),
			"{id}"
		);
	}
	assert_eq!(
		summary(&book.data, "drawdown").allowed_filings,
		[BillFiling::Bill, BillFiling::Scheduled]
	);
	file(&mut book, "drawdown", Filing::Bill);
	let found = book.at(TODAY);
	assert_eq!(
		found.left_to_pay,
		one(218_000),
		"a move is still in no figure"
	);
	let card = found
		.coming_up
		.iter()
		.find(|card| card.bill_id == "drawdown")
		.unwrap();
	assert_eq!((card.flow, card.in_left_to_pay), (BillFlow::Move, false));
}

// BL-7 example 6 and rule 6.
#[test]
fn bl_7_6_a_choice_the_direction_forbids_waits_until_it_fits_again() {
	let mut book = example_2();
	file(&mut book, "tires", Filing::Bill);
	let turn = |book: &mut Book, amount: i64| {
		let rule = book.data.rules.get_mut(&RuleId::new("rule-tires")).unwrap();
		let mut conditions: Vec<serde_json::Value> =
			serde_json::from_str(&rule.conditions_json).unwrap();
		for condition in &mut conditions {
			if condition["field"] == "amount" {
				condition["value"] = serde_json::json!(amount);
			}
		}
		rule.conditions_json = serde_json::to_string(&conditions).unwrap();
	};
	turn(&mut book, 48_000);
	assert_eq!(filed(&book.data, "tires"), BillFiling::Scheduled);
	assert_eq!(stored(&book, "tires"), Some(Filing::Bill), "kept");
	assert_eq!(
		summary(&book.data, "tires").stored_filing,
		Some(BillFiling::Bill),
		"the editor can show it again when the money turns back"
	);
	turn(&mut book, -48_000);
	assert_eq!(filed(&book.data, "tires"), BillFiling::Bill);
}

// BL-6: a refund is money received, never the last payment.
#[test]
fn bl_6_a_refund_is_not_the_last_payment() {
	let mut book = Book::new();
	book.monthly("gym", exact(-4_500), "2026-11-05");
	book.row("checking", "2026-10-05", -4_500, Some("gym"), None);
	book.row("checking", "2026-10-20", 1_200, Some("gym"), None);
	end(&mut book, "gym", false);
	let gym = summary(&book.data, "gym");
	assert_eq!(
		(gym.last_amount, gym.last_date.as_deref()),
		(Some(4_500), Some("2026-10-05"))
	);

	simple(
		&mut book,
		"pay",
		"employer",
		240_000,
		monthly("2026-11-30"),
		"2026-11-30",
	);
	book.row("checking", "2026-10-30", 240_000, Some("pay"), None);
	book.row("checking", "2026-11-02", -8_150, Some("pay"), None);
	end(&mut book, "pay", false);
	let pay = summary(&book.data, "pay");
	assert_eq!(
		(pay.last_amount, pay.last_date.as_deref()),
		(Some(240_000), Some("2026-10-30"))
	);
}

// BL-6 rule 9: rows, but none that went the item's own way.
#[test]
fn bl_6_an_item_with_only_a_refund_finishes_without_a_figure() {
	let mut book = Book::new();
	simple(
		&mut book,
		"course",
		"power",
		-9_000,
		once("2026-11-12"),
		"2026-11-12",
	);
	book.row("checking", "2026-11-12", 9_000, Some("course"), None);
	end(&mut book, "course", false);
	let course = summary(&book.data, "course");
	assert_eq!(
		(course.has_posted, course.last_amount, course.last_date),
		(true, None, None)
	);
	assert_eq!(course.finish, Some(BillFinish::Done));
}

// BL-7 rule 16, a schedule whose rule can't be read.
#[test]
fn bl_7_16_an_unreadable_schedule_is_filed_by_its_rows() {
	let mut book = Book::new();
	for (id, deleted) in [("gone", true), ("broken", false)] {
		book.monthly(id, exact(62_000), "2026-12-28");
		book.data.rules.remove(&RuleId::new(format!("rule-{id}")));
		book.data
			.schedules
			.get_mut(&ScheduleId::new(id))
			.unwrap()
			.tombstone = deleted;
	}
	let at = |book: &Book, id: &str| {
		veritas_session::filing::filing(
			&book.data,
			&LinkedRows::new(&book.data),
			&ScheduleId::new(id),
			day(TODAY),
		)
		.unwrap()
	};
	assert_eq!(at(&book, "gone"), Filing::Bill, "nothing linked");
	for id in ["gone", "broken"] {
		book.row("checking", "2026-10-05", 62_000, Some(id), None);
		assert_eq!(at(&book, id), Filing::Scheduled, "{id}: only money in");
	}
	let broken = summary(&book.data, "broken");
	assert_eq!(broken.allowed_filings, [BillFiling::Scheduled]);
	assert_eq!(broken.last_amount, Some(62_000));
	for id in ["gone", "broken"] {
		book.row("checking", "2026-03-05", -5_000, Some(id), None);
		assert_eq!(at(&book, id), Filing::Bill, "{id}: both ways");
	}
	assert_eq!(summary(&book.data, "broken").last_amount, Some(5_000));
}

// BL-7 example 7 and rule 15's table.
#[test]
fn bl_7_7_every_way_an_item_finishes() {
	let mut book = Book::new();
	book.monthly("gym", exact(-4_500), "2026-11-05");
	book.row("checking", "2026-10-05", -4_500, Some("gym"), None);
	end(&mut book, "gym", false);

	simple(
		&mut book,
		"move",
		"to-savings",
		-25_000,
		once("2026-03-10"),
		"2026-03-10",
	);
	book.transfer("checking", "savings", "2026-03-10", 25_000, "move");

	simple(
		&mut book,
		"gift",
		"power",
		-7_500,
		once("2026-12-31"),
		"2026-12-31",
	);
	end(&mut book, "gift", false);

	simple(
		&mut book,
		"save",
		"to-savings",
		-5_000,
		every("2026-11-06", Frequency::Weekly),
		"2026-12-04",
	);
	book.transfer("checking", "savings", "2026-11-27", 5_000, "save");
	end(&mut book, "save", false);

	simple(
		&mut book,
		"bonus",
		"employer",
		80_000,
		once("2026-11-20"),
		"2026-11-20",
	);
	book.row(
		"checking",
		"2026-11-20",
		80_000,
		Some("bonus"),
		Some("employer"),
	);
	file(&mut book, "bonus", Filing::Paycheck);

	simple(
		&mut book,
		"course",
		"power",
		-9_000,
		once("2026-11-12"),
		"2026-11-12",
	);
	book.row("checking", "2026-11-12", -9_000, Some("course"), None);
	file(&mut book, "course", Filing::Bill);

	let found = book.at(TODAY);
	let line = |bill: &BillSummary| {
		(
			bill.id.clone(),
			bill.finish.unwrap(),
			bill.last_amount,
			bill.last_date.clone(),
		)
	};
	let row = |id: &str, finish, amount: Option<i64>, date: Option<&str>| {
		(id.to_owned(), finish, amount, date.map(str::to_owned))
	};
	assert_eq!(
		found.ended.iter().map(line).collect::<Vec<_>>(),
		[
			row("course", BillFinish::Done, Some(9_000), Some("2026-11-12")),
			row("gym", BillFinish::Ended, Some(4_500), Some("2026-10-05")),
		]
	);
	assert_eq!(
		found.ended_paychecks.iter().map(line).collect::<Vec<_>>(),
		[row(
			"bonus",
			BillFinish::Done,
			Some(80_000),
			Some("2026-11-20")
		)]
	);
	assert_eq!(
		page(&book).finished.iter().map(line).collect::<Vec<_>>(),
		[
			row("save", BillFinish::Ended, Some(5_000), Some("2026-11-27")),
			row("move", BillFinish::Done, Some(25_000), Some("2026-03-10")),
			row("gift", BillFinish::Ended, None, None),
		]
	);
	file(&mut book, "gift", Filing::Bill);
	assert_eq!(
		filed(&book.data, "gift"),
		BillFiling::Bill,
		"an ended item can be re-filed"
	);
}

// BL-7 example 8 and rule 3.
#[test]
fn bl_7_8_a_paid_off_loan_with_no_details_moves_and_no_figure_does() {
	let mut book = Book::new();
	book.data.account_meta.clear();
	book.row("carloan", "2026-01-01", -35_000, None, None);
	simple(
		&mut book,
		"car",
		"to-carloan",
		-35_000,
		monthly("2026-12-30"),
		"2026-12-30",
	);
	let before = book.at(TODAY);
	assert_eq!(filed(&book.data, "car"), BillFiling::Bill);
	assert_eq!(before.left_to_pay, one(35_000));
	book.row("carloan", "2026-12-23", 35_000, None, None);
	assert_eq!(filed(&book.data, "car"), BillFiling::Scheduled);
	assert_eq!(book.at(TODAY).left_to_pay, before.left_to_pay);
	file(&mut book, "car", Filing::Bill);
	assert_eq!(
		filed(&book.data, "car"),
		BillFiling::Bill,
		"re-filing settles it"
	);
}

// BL-7 rules 8, 14 and 16.
#[test]
fn bl_7_16_every_schedule_is_in_one_place_and_a_deleted_one_only_in_paid() {
	let mut book = example_2();
	book.monthly("paused-bill", exact(-1_000), "2026-12-29");
	end(&mut book, "paused-bill", true);
	simple(
		&mut book,
		"paused-save",
		"to-savings",
		-1_000,
		monthly("2026-12-29"),
		"2026-12-29",
	);
	end(&mut book, "paused-save", true);
	book.monthly("dateless", exact(-1_000), "2026-12-29");
	book.data
		.schedules
		.get_mut(&ScheduleId::new("dateless"))
		.unwrap()
		.next_date = None;
	simple(
		&mut book,
		"old-move",
		"to-savings",
		-2_000,
		once("2026-12-10"),
		"2026-12-10",
	);
	book.transfer("checking", "savings", "2026-12-10", 2_000, "old-move");
	book.monthly("old-bill", exact(-3_000), "2026-12-11");
	book.row("checking", "2026-12-11", -3_000, Some("old-bill"), None);
	book.row(
		"checking",
		"2026-12-12",
		-4_000,
		Some("never-heard-of"),
		None,
	);
	for id in ["old-move", "old-bill"] {
		book.data
			.schedules
			.get_mut(&ScheduleId::new(id))
			.unwrap()
			.tombstone = true;
	}

	let found = book.at(TODAY);
	let automations = page(&book);
	assert_eq!(ids(&found.paused, |bill| &bill.id), ["paused-bill"]);
	assert_eq!(ids(&automations.paused, |bill| &bill.id), ["paused-save"]);
	assert_eq!(ids(&found.undated, |bill| &bill.id), ["dateless"]);
	assert_eq!(
		found.left_to_pay,
		one(218_000),
		"a paused item is in no figure"
	);

	let mut placed: Vec<String> = [
		ids(&found.needs_you, |card| &card.bill_id),
		ids(&found.coming_up, |card| &card.bill_id),
		ids(&found.paychecks, |card| &card.bill_id),
		ids(&found.undated, |bill| &bill.id),
		ids(&found.paused, |bill| &bill.id),
		ids(&found.ended, |bill| &bill.id),
		ids(&found.ended_paychecks, |bill| &bill.id),
		ids(&automations.needs_you, |card| &card.bill_id),
		ids(&automations.coming_up, |card| &card.bill_id),
		ids(&automations.undated, |bill| &bill.id),
		ids(&automations.paused, |bill| &bill.id),
		ids(&automations.finished, |bill| &bill.id),
	]
	.concat();
	placed.sort();
	let mut all = ids(&bills(&book.data, day(TODAY)).unwrap(), |bill| &bill.id);
	all.sort();
	assert_eq!(placed, all);

	assert_eq!(found.paid, 9_000);
	assert_eq!(
		found.paid_scheduled,
		ScheduledPaid {
			amount: 2_000,
			count: 1
		}
	);
	assert_eq!(
		ids(&found.paid_cards, |card| &card.bill_id),
		["old-bill", "never-heard-of"],
		"a schedule that is gone altogether counts as a bill"
	);
}

#[test]
fn an_icon_replaces_a_picture_and_the_letter_clears_both() {
	let mut book = Book::new();
	let id = book.monthly("rent", exact(-165_000), "2026-12-28");
	let mut png = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
	png.extend_from_slice(b"IHDR");
	png.extend_from_slice(&64u32.to_be_bytes());
	png.extend_from_slice(&64u32.to_be_bytes());
	let pick = |book: &mut Book, choice: BillIconChoice| {
		let rows = set_bill_icon(&book.data, &id, &choice).unwrap();
		book.data = applied(&book.data, &rows);
		let meta = &book.data.schedule_meta[&id];
		(meta.icon.clone(), meta.image.is_some())
	};
	assert_eq!(pick(&mut book, BillIconChoice::Image(png)), (None, true));
	assert_eq!(
		pick(&mut book, BillIconChoice::Icon("house".to_owned())),
		(Some("house".to_owned()), false)
	);
	assert_eq!(pick(&mut book, BillIconChoice::Letter), (None, false));
	for refused in [
		BillIconChoice::Icon("🏠🏠".to_owned()),
		BillIconChoice::Image(b"GIF89a".to_vec()),
	] {
		assert!(set_bill_icon(&book.data, &id, &refused).is_err());
	}
}

#[test]
fn an_icon_this_version_does_not_know_can_be_saved_unchanged() {
	let mut book = Book::new();
	let id = book.monthly("rent", exact(-165_000), "2026-12-28");
	let newer = BillIconChoice::Icon("hologram".to_owned());
	assert!(set_bill_icon(&book.data, &id, &newer).is_err());
	book.data.schedule_meta.entry(id.clone()).or_default().icon = Some("hologram".to_owned());
	assert!(set_bill_icon(&book.data, &id, &newer).unwrap().is_empty());
}

/// BL-8's example.
fn calendar_book() -> Book {
	let mut book = Book::new();
	book.monthly("rent", exact(-165_000), "2027-01-01");
	book.row("checking", "2026-12-01", -165_000, Some("rent"), None);
	add(
		&mut book,
		Plan {
			id: "cleaner",
			account: "checking",
			payee: "cleaner",
			amount: -8_000,
			date: every("2026-12-03", Frequency::Weekly),
			next: "2026-12-03",
			posts: false,
			category: None,
		},
	);
	book.bill(
		"paycheck",
		"checking",
		Some("employer"),
		Amount::About(Money::from_minor(240_000)),
		monthly("2026-12-31"),
		"2026-12-31",
		false,
		None,
	);
	book.row(
		"checking",
		"2026-12-18",
		251_240,
		Some("paycheck"),
		Some("employer"),
	);
	book.monthly("gym", exact(-4_500), "2026-12-29");
	end(&mut book, "gym", true);
	simple(
		&mut book,
		"tires",
		"power",
		-48_000,
		once("2026-12-30"),
		"2026-12-30",
	);
	book
}

fn month(book: &Book, year_month: &str) -> BillsCalendar {
	let first: CivilDate = day(&format!("{year_month}-01"));
	calendar(&book.data, first.year_month(), day(TODAY)).unwrap()
}

type Drawn = (String, Vec<(String, CalendarState, i64)>);

fn drawn(calendar: &BillsCalendar) -> Vec<Drawn> {
	calendar
		.days
		.iter()
		.map(|day| {
			(
				day.date.clone(),
				day.entries
					.iter()
					.map(|entry| (entry.bill_id.clone(), entry.state, entry.amount.low))
					.collect(),
			)
		})
		.collect()
}

fn on(date: &str, entries: &[(&str, CalendarState, i64)]) -> Drawn {
	(
		date.to_owned(),
		entries
			.iter()
			.map(|(id, state, amount)| ((*id).to_owned(), *state, *amount))
			.collect(),
	)
}

// BL-8's example, and rules 1 to 5, 8 and 9.
#[test]
fn bl_8_the_worked_example() {
	use CalendarState::{Due, Missed, Paid, Paused, Received, Upcoming};
	let book = calendar_book();
	let december = month(&book, "2026-12");
	assert_eq!(
		drawn(&december),
		[
			on("2026-12-01", &[("rent", Paid, 165_000)]),
			on("2026-12-03", &[("cleaner", Missed, 8_000)]),
			on("2026-12-10", &[("cleaner", Missed, 8_000)]),
			on("2026-12-17", &[("cleaner", Missed, 8_000)]),
			on("2026-12-18", &[("paycheck", Received, 251_240)]),
			on("2026-12-24", &[("cleaner", Due, 8_000)]),
			on("2026-12-29", &[("gym", Paused, 4_500)]),
			on("2026-12-30", &[("tires", Upcoming, 48_000)]),
			on(
				"2026-12-31",
				&[
					("cleaner", Upcoming, 8_000),
					("paycheck", Upcoming, 240_000)
				]
			),
		]
	);
	let totals: Vec<_> = december
		.days
		.iter()
		.map(|day| (day.to_pay.low, day.paid, day.coming_in.low, day.received))
		.collect();
	assert_eq!(
		totals,
		[
			(0, 165_000, 0, 0),
			(8_000, 0, 0, 0),
			(8_000, 0, 0, 0),
			(8_000, 0, 0, 0),
			(0, 0, 0, 251_240),
			(8_000, 0, 0, 0),
			(0, 0, 0, 0),
			(48_000, 0, 0, 0),
			(8_000, 0, 240_000, 0),
		]
	);
	assert!(december.days[8].coming_in.about);
	assert_eq!(december.days[7].entries[0].filing, BillFiling::Scheduled);
	let found = book.at(TODAY);
	assert_eq!(found.paid, 165_000);
	assert_eq!(found.left_to_pay, one(88_000));
	assert_eq!(found.coming_in, figure(240_000, 240_000, true, 0));
}

// BL-6 rule 7 on the calendar.
#[test]
fn bl_8_a_move_its_own_account_receives_is_expected_as_on_its_card() {
	let mut book = Book::new();
	for (id, account, payee, amount) in [
		("drawdown", "checking", "to-brokerage", 100_000),
		("sell", "brokerage", "to-savings", -100_000),
	] {
		add(
			&mut book,
			Plan {
				id,
				account,
				payee,
				amount,
				date: monthly("2026-12-28"),
				next: "2026-12-28",
				posts: false,
				category: None,
			},
		);
	}
	simple(
		&mut book,
		"pay",
		"employer",
		240_000,
		monthly("2026-12-28"),
		"2026-12-28",
	);
	let december = month(&book, "2026-12");
	let receives: Vec<_> = december.days[0]
		.entries
		.iter()
		.map(|entry| (entry.bill_id.as_str(), entry.flow, entry.receives))
		.collect();
	assert_eq!(
		receives,
		[
			("drawdown", BillFlow::Move, true),
			("pay", BillFlow::In, true),
			("sell", BillFlow::Move, false),
		]
	);
}

// BL-8's "Paid early".
#[test]
fn bl_8_a_payment_dated_today_empties_the_dates_it_covers() {
	let mut book = calendar_book();
	book.row("checking", TODAY, -8_000, Some("cleaner"), None);
	let december = month(&book, "2026-12");
	let dates: Vec<&str> = december.days.iter().map(|day| day.date.as_str()).collect();
	assert_eq!(
		dates,
		[
			"2026-12-01",
			"2026-12-18",
			"2026-12-24",
			"2026-12-29",
			"2026-12-30",
			"2026-12-31"
		]
	);
	assert_eq!(
		(december.days[2].entries[0].state, december.days[2].paid),
		(CalendarState::Paid, 8_000)
	);
	let found = book.at(TODAY);
	assert_eq!((found.left_to_pay, found.paid), (one(56_000), 173_000));
}

// BL-8 rule 9 over three months, and rules 5 and 7.
#[test]
fn bl_8_9_the_days_add_up_to_the_figures_and_other_months_hold_their_own() {
	let mut book = calendar_book();
	book.monthly(
		"water",
		Amount::Between(Money::from_minor(-4_000), Money::from_minor(-6_000)),
		"2026-11-20",
	);
	let months: Vec<_> = ["2026-11", "2026-12", "2027-01"]
		.map(|name| month(&book, name))
		.into();
	let found = book.at(TODAY);
	let through = found.through.clone();
	let counted: Vec<_> = months
		.iter()
		.flat_map(|month| &month.days)
		.filter(|day| day.date <= through)
		.collect();
	assert_eq!(
		counted.iter().map(|day| day.to_pay.low).sum::<i64>(),
		found.left_to_pay.low
	);
	assert_eq!(
		counted.iter().map(|day| day.to_pay.high).sum::<i64>(),
		found.left_to_pay.high
	);
	assert_eq!(
		counted.iter().map(|day| day.coming_in.low).sum::<i64>(),
		found.coming_in.low
	);
	assert_eq!(
		months[1].days.iter().map(|day| day.paid).sum::<i64>(),
		found.paid
	);
	assert_eq!(
		drawn(&months[0]),
		[on("2026-11-20", &[("water", CalendarState::Missed, 4_000)])],
		"no paused date before today, and a missed one stays"
	);
	assert!(
		months[2]
			.days
			.iter()
			.flat_map(|day| &day.entries)
			.all(|entry| matches!(entry.state, CalendarState::Upcoming | CalendarState::Paused))
	);
}

// BL-8 rules 2, 4 and 6: moves, payments entered ahead, two on one day, and
// what an ended or deleted schedule leaves behind.
#[test]
fn bl_8_4_payments_sit_where_the_money_moved() {
	let mut book = Book::new();
	book.monthly("phone", exact(-3_000), "2026-12-15");
	book.row("checking", "2026-12-28", -3_000, Some("phone"), None);
	book.row("checking", "2026-12-28", -1_000, Some("phone"), None);
	end(&mut book, "phone", false);
	book.monthly("old", exact(-2_000), "2026-12-09");
	book.row("checking", "2026-12-09", -2_000, Some("old"), Some("power"));
	book.data
		.schedules
		.get_mut(&ScheduleId::new("old"))
		.unwrap()
		.tombstone = true;
	simple(
		&mut book,
		"drawdown",
		"to-brokerage",
		100_000,
		monthly("2026-12-26"),
		"2026-12-26",
	);
	let december = month(&book, "2026-12");
	assert_eq!(
		drawn(&december),
		[
			on("2026-12-09", &[("old", CalendarState::Paid, 2_000)]),
			on(
				"2026-12-26",
				&[("drawdown", CalendarState::Upcoming, 100_000)]
			),
			on("2026-12-28", &[("phone", CalendarState::Paid, 4_000)]),
		]
	);
	assert!(december.days[0].entries[0].deleted);
	assert_eq!(
		december.days[0].entries[0].payee_name.as_deref(),
		Some("power")
	);
	let phone = &december.days[2].entries[0];
	assert_eq!((phone.payment_count, phone.entered_ahead), (2, true));
	assert_eq!(
		(december.days[1].to_pay, december.days[1].coming_in),
		(one(0), one(0)),
		"a move is in no total"
	);
}
