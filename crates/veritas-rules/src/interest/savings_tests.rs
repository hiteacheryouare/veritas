use veritas_domain::{
	AccountId, AccountInterest, AccountRate, BudgetData, BudgetType, CivilDate, InterestKind,
	InterestPeriod, Money, PaidEvery, PeriodStatus, Posting, RateBasis, SavingsCompounding,
	SplitRole, Transaction, TransactionId,
};

use super::*;

const APY: i64 = 4_400_000;

fn day(text: &str) -> CivilDate {
	CivilDate::from(crate::js::strict_date(text).unwrap())
}

fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

fn row(id: &str, date: &str, amount: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new("savings"),
		date: day(date),
		amount: cents(amount),
		payee: None,
		category: None,
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}
}

struct Bank {
	budget: BudgetData,
	settings: AccountInterest,
	rows: Vec<Transaction>,
}

impl Bank {
	fn new(rows: &[(&str, i64)]) -> Self {
		let account = AccountId::new("savings");
		let mut bank = Bank {
			budget: BudgetData::empty(BudgetType::Envelope),
			settings: AccountInterest {
				account,
				active: true,
				kind: InterestKind::Savings {
					posting: Posting::Ask,
					paid_every: PaidEvery::Month,
					compounding: SavingsCompounding::Daily,
					category: None,
				},
				interest_day: 31,
				accrue_from: day("2027-01-01"),
				periods_from: day("2027-01-01"),
				unpaid_at_start: None,
				unpaid_asked_on: None,
				rate_check_months: None,
				rate_confirmed_on: None,
				remind_on: None,
				known_balance: None,
				earlier_balance: None,
				last_paid: None,
				first_due: None,
				included_through: None,
				set_up_paid: None,
				left_unpaid: None,
			},
			rows: Vec::new(),
		};
		for (at, (date, amount)) in rows.iter().enumerate() {
			bank.rows.push(row(&format!("row-{at}"), date, *amount));
		}
		bank.rate(None, APY, RateBasis::Apy);
		bank
	}

	fn rate(&mut self, from: Option<&str>, rate_e8: i64, basis: RateBasis) {
		let rate = AccountRate {
			from: from.map(day),
			basis,
			..AccountRate::first(AccountId::new("savings"), rate_e8)
		};
		self.budget.account_rates.insert(rate.key(), rate);
	}

	fn paid(&mut self, every: PaidEvery, compounding: SavingsCompounding) {
		self.settings.kind = InterestKind::Savings {
			posting: Posting::Ask,
			paid_every: every,
			compounding,
			category: None,
		};
	}

	fn record(&mut self, start: &str, end: &str, status: PeriodStatus, row: Option<&str>) {
		let period = InterestPeriod {
			account: AccountId::new("savings"),
			start: day(start),
			end: day(end),
			status,
			transaction: row.map(TransactionId::new),
			computed: None,
			holds: None,
			took_unpaid: None,
		};
		self.budget
			.interest_periods
			.insert((period.account.clone(), period.end), period);
	}

	fn interest(&self) -> SavingsInterest<'_> {
		let rows = self.rows.iter().collect();
		SavingsInterest::of(&self.budget, &self.settings, rows)
			.unwrap()
			.unwrap()
	}

	fn tiles(&self, today: &str) -> Vec<(String, i64)> {
		self.interest()
			.tiles(day(today))
			.unwrap()
			.into_iter()
			.map(|tile| (tile.end.to_string(), tile.interest.minor()))
			.collect()
	}

	fn january(&self) -> i64 {
		self.tiles("2027-02-01")[0].1
	}
}

const OPENED: &str = "2026-01-01";

/// INT-5.8, S-1 to S-10.
#[test]
fn the_specs_january_and_february() {
	let mut plain = Bank::new(&[(OPENED, 1_000_000)]);
	assert_eq!(plain.january(), 3_664, "S-1");
	assert_eq!(
		plain.tiles("2027-03-01")[1].1,
		3_321,
		"as if January was added"
	);

	let mut nominal = Bank::new(&[(OPENED, 1_000_000)]);
	nominal.rate(None, APY, RateBasis::Nominal);
	assert_eq!(nominal.january(), 3_744, "S-2");
	nominal.paid(PaidEvery::Month, SavingsCompounding::WhenPaid);
	assert_eq!(nominal.january(), 3_737, "S-2 when paid");

	plain.rows.push(row("january", "2027-01-31", 3_664));
	plain.record(
		"2027-01-01",
		"2027-01-31",
		PeriodStatus::Booked,
		Some("january"),
	);
	assert_eq!(plain.tiles("2027-03-01")[1].1, 3_321, "S-3");
	assert_eq!(plain.january(), 3_664, "its own row is left out");

	let mut rejected = Bank::new(&[(OPENED, 1_000_000)]);
	rejected.record("2027-01-01", "2027-01-31", PeriodStatus::Rejected, None);
	assert_eq!(rejected.tiles("2027-03-01")[1].1, 3_309, "S-4");

	assert_eq!(
		Bank::new(&[("2027-01-15", 1_000_000)]).january(),
		2_008,
		"S-5"
	);
	let moving = [
		(OPENED, 1_000_000),
		("2027-01-11", 500_000),
		("2027-01-21", -300_000),
	];
	assert_eq!(Bank::new(&moving).january(), 4_514, "S-6");

	let mut lower = Bank::new(&[(OPENED, 1_000_000)]);
	lower.rate(Some("2027-01-16"), 4_000_000, RateBasis::Apy);
	assert_eq!(lower.january(), 3_495, "S-7");

	let mut leap = Bank::new(&[(OPENED, 1_000_000)]);
	leap.settings.periods_from = day("2028-02-01");
	assert_eq!(
		leap.tiles("2028-03-01"),
		[("2028-02-29".to_owned(), 3_427)],
		"S-8"
	);

	let overdrawn = [(OPENED, 1_000_000), ("2027-01-11", -1_000_100)];
	assert_eq!(Bank::new(&overdrawn).january(), 1_180, "S-10");
}

/// INT-3.6: 3671 entered for January and dated Feb 1.
#[test]
fn a_moved_row_belongs_to_its_period_and_counts_from_its_own_day() {
	let mut bank = Bank::new(&[(OPENED, 1_000_000)]);
	bank.rows.push(row("january", "2027-02-01", 3_671));
	bank.record(
		"2027-01-01",
		"2027-01-31",
		PeriodStatus::Booked,
		Some("january"),
	);
	assert_eq!(bank.tiles("2027-03-01")[1].1, 3_321);
	bank.rows.push(row("late", "2027-01-20", 50_000));
	assert!(bank.january() > 3_664);
}

#[test]
fn days_before_the_first_rate_build_nothing() {
	let mut bank = Bank::new(&[(OPENED, 1_000_000)]);
	bank.budget.account_rates.clear();
	assert_eq!(bank.january(), 0);
	bank.rate(Some("2027-01-16"), 4_000_000, RateBasis::Apy);
	assert!((1..3_495).contains(&bank.january()));
	bank.rate(None, 0, RateBasis::Apy);
	bank.budget.account_rates.pop_last();
	assert_eq!(bank.january(), 0, "0% is a rate");
}

#[test]
fn quarters_run_from_the_day_after_interest_last_arrived() {
	let mut bank = Bank::new(&[(OPENED, 25_000_000)]);
	bank.paid(PaidEvery::Quarter, SavingsCompounding::Daily);
	let ends: Vec<String> = bank
		.tiles("2027-12-31")
		.into_iter()
		.map(|(end, _)| end)
		.collect();
	assert_eq!(ends, ["2027-03-31", "2027-06-30", "2027-09-30"]);
}

/// INT-5.7: a January still waiting keeps its days when later ones are retiled.
#[test]
fn a_changed_interest_day_leaves_what_waits_alone() {
	let mut bank = Bank::new(&[(OPENED, 1_000_000)]);
	bank.record("2027-01-01", "2027-01-31", PeriodStatus::Held, None);
	bank.settings.interest_day = 15;
	bank.settings.periods_from = day("2027-02-01");
	let tiles = bank.interest().tiles(day("2027-03-20")).unwrap();
	let found: Vec<_> = tiles
		.iter()
		.map(|tile| (tile.start.to_string(), tile.end.to_string(), tile.state))
		.collect();
	assert_eq!(
		found,
		[
			("2027-01-01", "2027-01-31", TileState::Held),
			("2027-02-01", "2027-02-15", TileState::Due),
			("2027-02-16", "2027-03-15", TileState::Due),
		]
		.map(|(start, end, state)| (start.to_owned(), end.to_owned(), state))
	);
}

#[test]
fn the_last_period_runs_to_the_closing_day() {
	let bank = Bank::new(&[(OPENED, 1_000_000)]);
	let last = bank.interest().through(day("2027-02-10")).unwrap().unwrap();
	assert_eq!(
		(last.start, last.end),
		(day("2027-02-01"), day("2027-02-10"))
	);
	assert!(last.interest > Money::ZERO);
	let month_end = bank.interest().through(day("2027-01-31")).unwrap().unwrap();
	assert_eq!(month_end.interest, cents(3_664));
}

#[test]
fn the_largest_balance_and_rate_overflow_as_an_error() {
	let mut bank = Bank::new(&[(OPENED, i64::MAX)]);
	bank.rate(None, 100_000_000, RateBasis::Nominal);
	assert!(bank.interest().tiles(day("2029-01-01")).is_err());
}
