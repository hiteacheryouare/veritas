use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AccountRate, AddedInterest, CivilDate, InterestPeriod, InterestSpan, LoanMethod,
	Money, PeriodStatus, RateBasis, RateHistory, ScheduleId, SmallestUnit, SpanReason,
	TransactionId, UnpaidFigureId,
};

use super::loan::Workable;
use super::*;

fn day(text: &str) -> CivilDate {
	CivilDate::from(crate::js::strict_date(text).unwrap())
}

fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

fn rates(entries: &[(Option<&str>, i64)]) -> RateHistory {
	let entries: Vec<AccountRate> = entries
		.iter()
		.map(|(from, rate_e8)| AccountRate {
			account: AccountId::new("loan"),
			from: from.map(day),
			rate_e8: *rate_e8,
			basis: RateBasis::Nominal,
			waives_unpaid: false,
		})
		.collect();
	RateHistory::from_rates(entries.iter(), 12).unwrap()
}

fn loan(method: LoanMethod, due: u8, accrue_from: &str, owed: i64, rate_e8: i64) -> LoanInterest {
	LoanInterest {
		method,
		added: AddedInterest::Simple,
		day: due,
		accrue_from: day(accrue_from),
		last_paid: None,
		included: None,
		set_up_paid: None,
		figures: Vec::new(),
		rates: rates(&[(None, rate_e8)]),
		unit: SmallestUnit::CENT,
		stored: None,
		bills: Vec::new(),
		spans: Vec::new(),
		periods: Vec::new(),
		fixed: BTreeSet::new(),
		workable: Workable::default(),
		keeps_rows: false,
		before: Before::default(),
		rows: vec![LoanRow {
			id: None,
			date: day("2020-01-01"),
			amount: cents(-owed),
			adds: None,
			paid: false,
			waits: false,
		}],
		payments: Vec::new(),
	}
}

/// A mortgage due on the 1st, with January 2027 paid.
fn mortgage() -> LoanInterest {
	loan(LoanMethod::Monthly, 1, "2027-01-02", 30_000_000, 4_625_000)
}

fn auto_loan() -> LoanInterest {
	loan(LoanMethod::Daily365, 10, "2027-01-10", 2_000_000, 7_250_000)
}

fn student_loan() -> LoanInterest {
	loan(
		LoanMethod::Daily36525,
		31,
		"2027-01-01",
		1_200_000,
		6_800_000,
	)
}

fn span(from: &str, until: Option<&str>, capitalizes_on: Option<&str>) -> InterestSpan {
	InterestSpan {
		account: AccountId::new("loan"),
		from: day(from),
		until: until.map(day),
		capitalizes_on: capitalizes_on.map(day),
		reason: SpanReason::NotPaying,
		asked_paying: false,
	}
}

/// What was unpaid when a loan never paid was set up.
fn unpaid(on: &str, all: i64) -> Figure {
	Figure {
		id: UnpaidFigureId::new("typed"),
		day: day(on),
		never_paid: true,
		all: cents(all),
		status: PeriodStatus::Booked,
		transaction: None,
		entry: None,
		fixed: false,
	}
}

fn payment(on: &str, interest: i64, principal: i64) -> LoanPayment {
	LoanPayment {
		row: None,
		on: day(on),
		order: 0.0,
		bill: None,
		dates: Vec::new(),
		on_each: Vec::new(),
		interest: cents(interest),
		principal: cents(principal),
		total: cents(interest + principal),
	}
}

impl LoanInterest {
	fn prefill(&self, on: &str) -> i64 {
		self.prefill_of(&payment(on, 0, 0))
	}

	fn prefill_of(&self, payment: &LoanPayment) -> i64 {
		self.due_with(payment).unwrap().unwrap().minor()
	}

	fn take(&mut self, payment: LoanPayment) {
		self.rows.push(LoanRow {
			id: None,
			date: payment.on,
			amount: payment.principal,
			adds: None,
			paid: true,
			waits: false,
		});
		self.payments.push(LoanPayment {
			order: self.payments.len() as f64,
			..payment
		});
	}

	fn paid(mut self, on: &str, interest: i64, principal: i64) -> Self {
		self.take(payment(on, interest, principal));
		self
	}

	fn owed_after(&self, on: &str) -> i64 {
		self.owes_on(on).1
	}

	fn owes_on(&self, on: &str) -> (i64, i64) {
		let unpaid = self.unpaid(day(on)).unwrap();
		let owed: i64 = self
			.rows
			.iter()
			.filter(|row| row.date <= day(on))
			.map(|row| -row.amount.minor())
			.sum();
		(unpaid.interest.minor(), owed)
	}

	fn added(&self, today: &str) -> Vec<(String, i64)> {
		self.tiles(day(today))
			.unwrap()
			.into_iter()
			.map(|tile| (tile.end.to_string(), tile.interest.minor()))
			.collect()
	}

	/// Adds what a period comes to, as the daily run does.
	fn book(&mut self, today: &str) {
		loop {
			let due = self
				.tiles(day(today))
				.unwrap()
				.into_iter()
				.find(|tile| tile.state == TileState::Due && tile.interest > Money::ZERO);
			let Some(tile) = due else { break };
			self.answer(&tile, PeriodStatus::Booked, tile.interest.minor());
		}
	}

	fn answer(&mut self, tile: &Tile, status: PeriodStatus, interest: i64) {
		let typed = tile.unpaid.as_ref();
		let id = typed.map_or_else(|| tile.end.to_string(), ToString::to_string);
		let id = TransactionId::new(id);
		if status == PeriodStatus::Booked {
			self.rows.push(LoanRow {
				id: Some(id.clone()),
				date: tile.end,
				amount: cents(-interest),
				adds: Some(match typed {
					Some(figure) => Adds::Unpaid {
						figure: figure.clone(),
						after: false,
					},
					None => Adds::Period(tile.end),
				}),
				paid: false,
				waits: false,
			});
		}
		if let Some(typed) = typed {
			let mut figures = self.figures.iter_mut();
			let figure = figures.find(|figure| &figure.id == typed).unwrap();
			figure.status = status;
			if status == PeriodStatus::Booked {
				(figure.transaction, figure.entry) = (Some(id), Some((tile.end, cents(interest))));
			}
			return;
		}
		self.periods.push(InterestPeriod {
			account: AccountId::new("loan"),
			start: tile.start,
			end: tile.end,
			status,
			transaction: (status == PeriodStatus::Booked).then_some(id),
			computed: Some(cents(-tile.interest.minor())),
			holds: tile.holds,
		});
	}
}

fn rows(expected: &[(&str, i64)]) -> Vec<(String, i64)> {
	expected
		.iter()
		.map(|(end, interest)| ((*end).to_owned(), *interest))
		.collect()
}

/// INT-11: the days a row's figure is for, which its own dates don't say.
#[test]
fn a_row_knows_which_days_its_figure_holds() {
	let held = |mut loan: LoanInterest, today: &str| -> Vec<String> {
		loan.book(today);
		let days = loan.periods.iter().map(|period| period.holds.unwrap());
		days.map(|days| format!("{} to {}", days.from, days.through))
			.collect()
	};
	let mut monthly = mortgage();
	monthly.spans = vec![
		span("2027-01-02", Some("2027-02-16"), None),
		span("2027-02-20", None, None),
	];
	assert_eq!(
		held(monthly.clone(), "2027-03-02"),
		[
			"2027-01-01 to 2027-01-31",
			"2027-02-01 to 2027-02-16",
			"2027-02-17 to 2027-02-28",
		]
	);
	monthly.figures = vec![unpaid("2027-01-02", 5_000)];
	assert_eq!(
		held(monthly, "2027-02-02"),
		["2027-01-01 to 2027-01-31"],
		"what was unpaid at the start is from before it"
	);

	let mut daily = student_loan();
	daily.spans = vec![span("2027-02-11", None, None)];
	assert_eq!(
		held(daily.clone().paid("2027-02-10", 9_000, 1_000), "2027-04-01"),
		["2027-02-10 to 2027-02-28", "2027-03-01 to 2027-03-31"]
	);
	assert_eq!(
		held(daily.paid("2027-02-10", 100, 0), "2027-04-01"),
		["2027-01-01 to 2027-02-28", "2027-03-01 to 2027-03-31"],
		"it took what the payment left short"
	);
}

/// INT-4.2: a monthly payment pays the month before it, at that month's rate.
#[test]
fn a_new_rate_counts_from_the_month_after_it_changes() {
	for from in ["2027-03-01", "2027-02-16", "2027-02-03"] {
		let mut loan = mortgage();
		loan.rates = rates(&[(None, 4_625_000), (Some(from), 5_625_000)]);
		loan = loan.paid("2027-02-01", 115_625, 0);
		assert_eq!(loan.prefill("2027-03-01"), 115_625, "{from}");
		loan = loan.paid("2027-03-01", 115_625, 0);
		assert_eq!(loan.prefill("2027-04-01"), 140_625, "{from}");
	}
	for from in ["2027-02-01", "2027-02-02"] {
		let mut loan = mortgage();
		loan.rates = rates(&[(None, 4_625_000), (Some(from), 5_625_000)]);
		loan = loan.paid("2027-02-01", 115_625, 0);
		assert_eq!(loan.prefill("2027-03-01"), 140_625, "{from}");
	}
}

#[test]
fn a_first_month_that_began_with_no_rate_takes_the_one_it_ends_with() {
	let mut loan = mortgage();
	loan.rates = rates(&[
		(Some("2027-01-20"), 4_625_000),
		(Some("2027-02-01"), 5_625_000),
	]);
	assert_eq!(loan.prefill("2027-02-01"), 140_625);
	loan.rates = rates(&[(Some("2027-01-20"), 4_625_000)]);
	assert_eq!(loan.prefill("2027-02-01"), 115_625);
	loan.rates = rates(&[(Some("2027-02-10"), 4_625_000)]);
	assert_eq!(loan.prefill("2027-02-01"), 0);
}

#[test]
fn a_zero_rate_between_two_due_dates_changes_nothing() {
	let zero = |from: &'static str, until: &'static str| {
		let mut loan = mortgage();
		loan.rates = rates(&[(None, 4_625_000), (Some(from), 0), (Some(until), 4_625_000)]);
		loan.paid("2027-02-01", 115_625, 0)
	};
	let between = zero("2027-02-05", "2027-02-25");
	assert_eq!(between.prefill("2027-03-01"), 115_625);
	let mut over_one = zero("2027-02-20", "2027-03-10");
	assert_eq!(over_one.prefill("2027-03-01"), 115_625);
	over_one = over_one.paid("2027-03-01", 115_625, 0);
	assert_eq!(over_one.prefill("2027-04-01"), 0);
}

/// INT-4.3: what is owed grows toward the figure its month comes to.
#[test]
fn what_is_unpaid_builds_at_the_rate_its_month_is_charged() {
	let changes = |to: i64, from: i64| {
		let mut loan = mortgage();
		loan.rates = rates(&[(None, from), (Some("2027-02-16"), to)]);
		let paid = if from == 0 { 0 } else { 115_625 };
		let loan = loan.paid("2027-02-01", paid, 100);
		let unpaid = |on: &str| loan.unpaid(day(on)).unwrap().interest.minor();
		["2027-02-15", "2027-02-28", "2027-03-01", "2027-03-31"].map(unpaid)
	};
	assert_eq!(changes(4_625_000, 0), [0, 0, 0, 114_041]);
	assert_eq!(changes(0, 4_625_000), [53_219, 102_637, 115_625, 115_625]);
}

#[test]
fn interest_added_while_nobody_pays_changes_rate_a_month_later_too() {
	let mut loan = mortgage();
	loan.rates = rates(&[(None, 4_625_000), (Some("2027-02-16"), 5_625_000)]);
	loan.spans = vec![span("2027-01-02", Some("2027-04-16"), None)];
	assert_eq!(
		loan.added("2027-05-01"),
		rows(&[
			("2027-02-01", 115_625),
			("2027-03-01", 115_625),
			("2027-04-01", 140_625),
			("2027-04-16", 75_000),
		])
	);
}

#[test]
fn a_regular_payment_carries_one_month_early_or_late() {
	for on in ["2027-02-01", "2027-01-22", "2027-02-05"] {
		assert_eq!(mortgage().prefill(on), 115_625, "{on}");
	}
	assert_eq!(mortgage().prefill("2027-01-15"), 0, "extra principal");
	assert_eq!(mortgage().prefill("2027-01-28"), 115_625);
	let after = mortgage().paid("2027-01-28", 115_625, 0);
	assert_eq!(after.prefill("2027-02-01"), 0);
	let after = mortgage().paid("2027-02-01", 115_625, 43_375);
	assert_eq!(after.prefill("2027-03-01"), 115_458, "INT-4.4");
}

#[test]
fn a_missed_month_is_still_due() {
	assert_eq!(mortgage().prefill("2027-03-01"), 231_250);
	let both = mortgage().paid("2027-03-01", 231_250, 86_750);
	assert_eq!(both.unpaid(day("2027-03-01")).unwrap(), Unpaid::default());
	let one = mortgage().paid("2027-03-01", 115_625, 43_375);
	assert_eq!(
		one.unpaid(day("2027-03-01")).unwrap(),
		Unpaid {
			interest: cents(115_625),
			months: 1
		}
	);
	let lower = mortgage().paid("2027-03-01", 115_600, 43_400);
	assert_eq!(
		lower.owes_on("2027-03-01").0,
		115_625,
		"nothing of February"
	);
}

#[test]
fn a_lender_below_ours_leaves_nothing_behind() {
	let mut low = mortgage();
	for month in ["2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01"] {
		low = low.paid(month, 106_250, 52_750);
		assert_eq!(low.owes_on(month).0, 0, "{month}");
	}
}

#[test]
fn a_new_mortgage_carries_one_month_on_its_first_due_date() {
	let mut new = loan(LoanMethod::Monthly, 1, "2027-04-02", 30_000_000, 4_625_000);
	new.rows[0].date = day("2027-03-10");
	assert_eq!(new.prefill("2027-05-01"), 115_625);
	assert_eq!(new.prefill("2027-04-10"), 0);
}

/// INT-11.1: January was paid Dec 28 or Jan 5, and tracking starts after it.
#[test]
fn the_payment_tracking_starts_from_is_for_the_month_before() {
	for on in ["2026-12-28", "2027-01-05"] {
		let paid = mortgage().paid(on, 115_625, 43_375);
		let base = if on == "2026-12-28" { 115_458 } else { 115_625 };
		assert_eq!(paid.prefill("2027-02-01"), base, "{on}");
	}
}

#[test]
fn every_two_weeks_pays_each_month_once() {
	let mut paid = mortgage();
	paid.accrue_from = day("2026-12-02");
	let mut table = vec![("2027-01-01", 0, 29_920_500)];
	paid.accrue_from = day("2027-01-02");
	paid.rows.push(LoanRow {
		id: None,
		date: day("2027-01-01"),
		amount: cents(79_500),
		adds: None,
		paid: true,
		waits: false,
	});
	table.extend([
		("2027-01-15", 0, 29_841_000),
		("2027-01-29", 79_500, 29_841_000),
		("2027-02-12", 35_819, 29_797_319),
		("2027-02-26", 79_500, 29_797_319),
		("2027-03-12", 35_512, 29_753_331),
	]);
	for (on, interest, owed) in &table[1..] {
		let due = paid.prefill(on).min(79_500);
		assert_eq!(due, *interest, "{on}");
		paid = paid.paid(on, due, 79_500 - due);
		assert_eq!(paid.owed_after(on), *owed, "{on}");
	}
}

fn dated(on: &str, dates: &[(&str, Option<&str>)], interest: i64, principal: i64) -> LoanPayment {
	LoanPayment {
		bill: Some(ScheduleId::new("bill")),
		dates: dates
			.iter()
			.map(|(date, next)| BillDate {
				date: day(date),
				ahead: next.map(day),
			})
			.collect(),
		..payment(on, interest, principal)
	}
}

#[test]
fn a_bill_dated_before_the_due_day_pays_the_month_after_it() {
	let december = ("2026-12-25", Some("2027-01-25"));
	let january = ("2027-01-25", Some("2027-02-25"));
	let mut loan = mortgage();
	loan.accrue_from = day("2026-12-02");
	assert_eq!(
		loan.prefill_of(&dated("2026-12-25", &[december], 0, 0)),
		115_625
	);
	let both = dated("2027-01-25", &[december, january], 0, 0);
	assert_eq!(loan.prefill_of(&both), 231_250);
	loan.take(dated("2027-01-25", &[december, january], 231_250, 86_750));
	assert_eq!(loan.owes_on("2027-02-01").0, 0);
	let extra = dated("2027-01-20", &[("2027-01-20", None)], 0, 0);
	assert_eq!(mortgage().prefill_of(&extra), 0, "a second bill");
	let early = LoanInterest {
		accrue_from: day("2027-01-02"),
		..mortgage()
	};
	for bill_day in 1..=31u8 {
		let text = format!("2027-01-{bill_day:02}");
		if bill_day == 1 {
			continue;
		}
		let next = format!("2027-02-{:02}", bill_day.min(28));
		let due = early.prefill_of(&dated(&text, &[(&text, Some(&next))], 0, 0));
		assert_eq!(due, 115_625, "a bill on day {bill_day}");
	}
}

/// A row that pays one date and starts a later one leaves the same due as a
/// row for each.
#[test]
fn part_of_a_date_ahead_counts_when_paid_with_the_one_before() {
	let march = ("2027-02-01", Some("2027-03-01"));
	let april = ("2027-03-01", Some("2027-04-01"));
	let of = |dates: &[(&str, Option<&str>)], each: &[i64], [interest, principal]: [i64; 2]| {
		let on_each: Vec<Money> = each.iter().copied().map(cents).collect();
		LoanPayment {
			total: Money::checked_sum(on_each.iter().copied()).unwrap(),
			on_each,
			..dated("2027-02-01", dates, interest, principal)
		}
	};
	let mut together = mortgage();
	together.take(of(&[march, april], &[204_000, 30_000], [145_625, 43_375]));
	let mut apart = mortgage();
	apart.take(of(&[march], &[204_000], [115_625, 43_375]));
	apart.take(of(&[april], &[30_000], [30_000, 0]));
	let rest = dated("2027-03-01", &[april], 0, 0);
	let april_in_all =
		veritas_domain::month_interest(cents(30_000_000 - 43_375), 4_625_000, SmallestUnit::CENT)
			.unwrap();
	for loan in [&together, &apart] {
		assert_eq!(loan.prefill_of(&rest), april_in_all.minor() - 30_000);
	}
}

#[test]
fn only_the_first_payment_of_a_date_looks_ahead() {
	let mut loan = mortgage();
	let date = ("2027-01-25", Some("2027-02-25"));
	loan.take(dated("2027-01-25", &[date], 100_000, 0));
	let rest = dated("2027-01-27", &[date], 0, 0);
	assert_eq!(loan.prefill_of(&rest), 15_625);
	loan.take(dated("2027-01-27", &[date], 15_625, 43_375));
	assert_eq!(loan.prefill_of(&dated("2027-01-30", &[date], 0, 0)), 0);
}

#[test]
fn daily_interest_counts_the_days_since_the_last_payment() {
	assert_eq!(auto_loan().prefill("2027-02-10"), 12_315);
	assert_eq!(auto_loan().prefill("2027-02-21"), 16_685);
	assert_eq!(auto_loan().prefill("2027-03-10"), 23_438);
	let paid = auto_loan().paid("2027-02-10", 12_315, 32_685);
	assert_eq!(paid.prefill("2027-03-10"), 10_942);
	assert_eq!(paid.owed_after("2027-02-10"), 1_967_315);
	let extra = auto_loan().paid("2027-02-10", 12_315, 132_685);
	assert_eq!(extra.prefill("2027-03-10"), 10_385);
	let short = auto_loan().paid("2027-02-10", 10_000, 0);
	assert_eq!(short.owes_on("2027-02-10"), (2_315, 2_000_000));
	assert_eq!(short.prefill("2027-03-10"), 13_438);
	assert_eq!(short.prefill("2027-02-20"), 6_288, "INT-11");
	let january = auto_loan();
	assert_eq!(january.owes_on("2027-01-31").0, 8_342);
}

#[test]
fn a_deferred_loan_adds_each_months_days() {
	let mut deferred = student_loan();
	deferred.spans = vec![span("2027-01-01", Some("2027-06-30"), Some("2027-07-01"))];
	let six = rows(&[
		("2027-01-31", 6_926),
		("2027-02-28", 6_255),
		("2027-03-31", 6_926),
		("2027-04-30", 6_702),
		("2027-05-31", 6_926),
		("2027-06-30", 6_702),
	]);
	assert_eq!(deferred.added("2027-07-01"), six, "before any is added");
	deferred.book("2027-07-01");
	assert_eq!(deferred.added("2027-07-01"), six, "once they all are");
	assert_eq!(deferred.owed_after("2027-07-01"), 1_240_437);
	assert_eq!(deferred.prefill("2027-08-01"), 7_159, "capitalized");

	let mut simple = student_loan();
	simple.spans = vec![span("2027-01-01", Some("2027-06-30"), None)];
	simple.book("2027-07-01");
	assert_eq!(
		simple.prefill("2027-08-01"),
		6_926,
		"had it not capitalized"
	);

	let mut on = student_loan();
	on.spans = vec![span("2027-01-01", None, Some("2027-07-01"))];
	on.book("2027-09-01");
	assert_eq!(
		on.added("2027-09-01")[6..],
		rows(&[("2027-07-31", 7_159), ("2027-08-31", 7_159)])
	);

	let mut compounding = student_loan();
	compounding.added = AddedInterest::Capitalizing;
	compounding.rows[0].amount = cents(-1_240_437);
	compounding.accrue_from = day("2027-07-01");
	compounding.spans = vec![span("2027-07-01", None, None)];
	let two = rows(&[("2027-07-31", 7_159), ("2027-08-31", 7_200)]);
	assert_eq!(compounding.added("2027-09-01"), two);
	compounding.book("2027-09-01");
	assert_eq!(compounding.added("2027-09-01"), two, "its own row left out");
}

#[test]
fn forgiven_added_interest_leaves_the_base() {
	let mut forgiven = student_loan();
	forgiven.spans = vec![span("2027-01-01", Some("2027-06-30"), None)];
	forgiven.book("2027-07-01");
	forgiven.rows.push(LoanRow {
		id: None,
		date: day("2027-07-01"),
		amount: cents(40_437),
		adds: None,
		paid: false,
		waits: false,
	});
	assert_eq!(forgiven.prefill("2027-08-01"), 6_926);
	assert_eq!(forgiven.uncovered(day("2027-07-01")).unwrap(), Money::ZERO);
}

/// INT-4.1e and INT-10.6: the first payments after a deferment.
#[test]
fn added_interest_is_not_charged_again() {
	let mut loan = student_loan();
	loan.spans = vec![span("2027-01-01", Some("2027-02-28"), None)];
	loan.book("2027-03-01");
	assert_eq!(loan.uncovered(day("2027-03-01")).unwrap(), cents(13_181));
	assert_eq!(loan.prefill("2027-03-15"), 3_128);
	loan.take(payment("2027-03-15", 3_128, 6_872));
	assert_eq!(loan.prefill("2027-03-29"), 3_128);
	assert_eq!(loan.uncovered(day("2027-03-15")).unwrap(), cents(6_309));
}

#[test]
fn whole_transfers_leave_the_interest_to_be_added() {
	let mut whole = auto_loan();
	whole.accrue_from = day("2027-01-11");
	whole.spans = vec![span("2027-01-11", None, None)];
	whole.take(payment("2027-02-10", 0, 45_000));
	assert_eq!(whole.added("2027-02-11"), rows(&[("2027-02-10", 12_306)]));
	whole.book("2027-02-11");
	assert_eq!(whole.owed_after("2027-02-10"), 1_967_306);
}

#[test]
fn a_monthly_span_that_ends_midway_shares_its_month() {
	let mut paused = loan(LoanMethod::Monthly, 1, "2027-03-02", 30_000_000, 4_625_000);
	paused.spans = vec![span("2027-03-02", Some("2027-03-16"), None)];
	let part = rows(&[("2027-03-16", 59_677)]);
	assert_eq!(paused.added("2027-04-10"), part);
	paused.book("2027-04-10");
	assert_eq!(paused.added("2027-04-10"), part);
	assert_eq!(paused.prefill("2027-04-01"), 55_948);
	assert_eq!(paused.owes_on("2027-04-01").0, 55_948);
	assert_eq!(paused.owes_on("2027-03-17").0, 0);
	let paid = paused.paid("2027-04-01", 55_948, 103_052);
	assert_eq!(paid.owes_on("2027-04-01").0, 0);
}

#[test]
fn a_monthly_span_takes_what_is_owing_first() {
	let mut paused = mortgage();
	paused.spans = vec![span("2027-02-20", None, None)];
	assert_eq!(
		paused.added("2027-04-02"),
		rows(&[("2027-03-01", 231_250), ("2027-04-01", 115_625)])
	);
	let mut paid = mortgage().paid("2027-02-15", 231_250, 86_750);
	paid.spans = paused.spans;
	assert_eq!(
		paid.added("2027-04-02")[0],
		("2027-03-01".to_owned(), 0),
		"a month already paid gets no row"
	);
}

/// INT-3.6: what the person did with a row settles its month.
#[test]
fn a_row_edited_low_deleted_or_skipped_settles_its_month() {
	for (status, interest) in [(PeriodStatus::Booked, 113_000), (PeriodStatus::Rejected, 0)] {
		let mut paused = mortgage();
		paused.spans = vec![span("2027-01-02", None, None)];
		let tile = paused.tiles(day("2027-02-02")).unwrap().remove(0);
		assert_eq!(tile.interest, cents(115_625));
		paused.answer(&tile, status, interest);
		assert_eq!(
			paused.added("2027-03-02")[1],
			("2027-03-01".to_owned(), 115_625)
		);
	}
}

#[test]
fn a_promotion_and_an_interest_free_stretch_charge_nothing() {
	let mut promotion = loan(LoanMethod::Monthly, 1, "2027-05-02", 200_000, 0);
	promotion.rates = rates(&[(None, 0), (Some("2027-07-01"), 12_990_000)]);
	assert_eq!(promotion.prefill("2027-06-01"), 0);
	promotion = promotion.paid("2027-06-01", 0, 1);
	promotion.rows.pop();
	assert_eq!(promotion.prefill("2027-07-01"), 0, "June had no interest");
	promotion = promotion.paid("2027-07-01", 0, 1);
	promotion.rows.pop();
	assert_eq!(promotion.prefill("2027-08-01"), 2_165);

	let mut deferred = student_loan();
	deferred.rates = rates(&[
		(None, 6_800_000),
		(Some("2027-01-01"), 0),
		(Some("2027-03-01"), 6_800_000),
	]);
	deferred.spans = vec![span("2027-01-01", None, None)];
	assert_eq!(
		deferred.added("2027-04-01"),
		rows(&[("2027-01-31", 0), ("2027-02-28", 0), ("2027-03-31", 6_926)])
	);
}

#[test]
fn forgiven_interest_is_not_carried() {
	let plan = |waives: bool| {
		let mut loan = student_loan();
		loan.accrue_from = day("2027-03-01");
		let entries = [
			AccountRate {
				waives_unpaid: waives,
				..AccountRate::first(AccountId::new("loan"), 6_800_000)
			},
			AccountRate {
				from: Some(day("2027-04-02")),
				..AccountRate::first(AccountId::new("loan"), 6_800_000)
			},
		];
		loan.rates = RateHistory::from_rates(entries.iter(), 12).unwrap();
		loan.paid("2027-04-01", 5_000, 0)
	};
	assert_eq!(plan(false).owes_on("2027-04-01").0, 1_926);
	assert_eq!(plan(true).owes_on("2027-04-01").0, 0);
	assert_eq!(
		plan(true).prefill("2027-05-02"),
		6_926,
		"an ended waiver revives nothing"
	);
}

#[test]
fn nothing_is_suggested_inside_a_span_or_before_a_payment_with_interest() {
	let mut paused = auto_loan();
	paused.spans = vec![span("2027-02-01", Some("2027-03-31"), None)];
	let due = paused.due_with(&payment("2027-02-10", 0, 0)).unwrap();
	assert_eq!(due, Err(NoPrefill::Added));
	let paid = auto_loan().paid("2027-02-10", 12_315, 32_685);
	let due = paid.due_with(&payment("2027-02-01", 0, 0)).unwrap();
	assert_eq!(due, Err(NoPrefill::LaterPayment(day("2027-02-10"))));
}

#[test]
fn unpaid_interest_from_a_statement_is_due_first() {
	let mut behind = mortgage();
	behind.figures = vec![unpaid("2027-01-02", 50_000)];
	assert_eq!(behind.prefill("2027-02-01"), 165_625);
	let mut behind = auto_loan();
	behind.figures = vec![unpaid("2027-01-10", 1_000)];
	assert_eq!(behind.prefill("2027-02-10"), 13_315);
}

#[test]
fn a_whole_transfer_settles_only_what_was_due() {
	let late = mortgage().paid("2027-01-20", 0, 159_000);
	assert_eq!(late.prefill("2027-02-01"), 115_625);
	let on_time = mortgage().paid("2027-02-01", 0, 159_000);
	assert_eq!(on_time.owes_on("2027-02-01").0, 0);
}

#[test]
fn a_prepaid_installment_is_not_asked_for_again() {
	let ahead = mortgage().paid("2027-02-01", 231_083, 86_917);
	assert_eq!(ahead.owes_on("2027-03-01").0, 0, "loans.md LN-5");
}

#[test]
fn the_largest_balance_and_rate_overflow_as_an_error() {
	let large = loan(LoanMethod::Daily365, 1, "2027-01-01", i64::MAX, 100_000_000);
	assert!(large.unpaid(day("2029-01-01")).is_err());
}
