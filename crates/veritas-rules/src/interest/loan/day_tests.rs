use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AccountRate, AddedInterest, CivilDate, LoanMethod, Money, RateBasis, RateHistory,
	ScheduleId, SmallestUnit,
};

use super::{Before, BillDate, LoanInterest, LoanPayment, LoanRow, Workable};

const ON: &str = "2027-01-05";

const ORDERS: [[usize; 3]; 6] = [
	[0, 1, 2],
	[0, 2, 1],
	[1, 0, 2],
	[1, 2, 0],
	[2, 0, 1],
	[2, 1, 0],
];

fn day(text: &str) -> CivilDate {
	CivilDate::from(crate::js::strict_date(text).unwrap())
}

fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

/// 30000000 at 4.5%, with December 2026 paid.
fn loan(method: LoanMethod) -> LoanInterest {
	let rate = AccountRate {
		account: AccountId::new("loan"),
		from: None,
		rate_e8: 4_500_000,
		basis: RateBasis::Nominal,
		waives_unpaid: false,
	};
	LoanInterest {
		method,
		added: AddedInterest::Simple,
		day: 1,
		accrue_from: day("2026-12-02"),
		last_paid: None,
		included: None,
		set_up_paid: None,
		figures: Vec::new(),
		rates: RateHistory::from_rates([&rate].into_iter(), 12).unwrap(),
		unit: SmallestUnit::CENT,
		stored: None,
		bills: Vec::new(),
		spans: Vec::new(),
		periods: Vec::new(),
		fixed: BTreeSet::new(),
		workable: Workable::default(),
		before: Before::default(),
		rows: vec![LoanRow {
			id: None,
			date: day("2020-01-01"),
			amount: cents(-30_000_000),
			adds: None,
			paid: false,
			waits: false,
		}],
		payments: Vec::new(),
	}
}

fn payment(bill: Option<&str>, ahead: bool) -> LoanPayment {
	let date = BillDate {
		date: day(ON),
		ahead: ahead.then(|| day("2027-02-05")),
	};
	LoanPayment {
		row: None,
		on: day(ON),
		order: f64::INFINITY,
		bill: bill.map(ScheduleId::new),
		dates: bill.map(|_| date).into_iter().collect(),
		on_each: Vec::new(),
		interest: Money::ZERO,
		principal: Money::ZERO,
		total: Money::ZERO,
	}
}

/// INT-4.2: once a second bill pays on a day, a payment never changes what those
/// before it covered, in whatever order they are entered.
#[test]
fn a_payment_changes_nothing_the_ones_before_it_covered() {
	let mut checked = 0;
	for method in [LoanMethod::Monthly, LoanMethod::Daily365] {
		for bills in [(204_000, 100_000), (100_000, 100_000), (204_000, 20_000)] {
			for extra in [(0, 50_000), (10_000, 40_000), (10_000, 0)] {
				for order in ORDERS {
					let mut loan = loan(method);
					let mut paid_by = BTreeSet::new();
					for which in order {
						let mut paid = match which {
							0 => payment(Some("home"), true),
							1 => payment(Some("second"), false),
							_ => payment(None, false),
						};
						let filled = loan.due_with(&paid).unwrap().unwrap().minor();
						let (interest, principal) = match which {
							0 => (filled.min(bills.0), bills.0 - filled.min(bills.0)),
							1 => (filled.min(bills.1), bills.1 - filled.min(bills.1)),
							_ => extra,
						};
						paid.interest = cents(interest);
						paid.principal = cents(principal);
						paid.total = cents(interest + principal);
						paid.order = loan.payments.len() as f64;
						paid_by.extend(paid.bill.clone());

						let mut on_its_own = loan.walk(day(ON)).unwrap();
						on_its_own.pay_day(&[&paid]).unwrap();
						let on_its_own = format!("{:?}", on_its_own.covered);
						loan.payments.push(paid);
						if paid_by.len() > 1 {
							let all = loan.walk(day(ON)).unwrap();
							let case = format!("{method:?} {bills:?} {extra:?} {order:?}");
							assert_eq!(format!("{:?}", all.covered), on_its_own, "{case}");
							checked += 1;
						}
					}
				}
			}
		}
	}
	assert_eq!(checked, 2 * 3 * 3 * 8);
}
