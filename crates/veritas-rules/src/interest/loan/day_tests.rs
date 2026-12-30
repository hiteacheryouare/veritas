use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AccountRate, AddedInterest, CivilDate, LoanMethod, Money, RateBasis, RateHistory,
	ScheduleId, SmallestUnit,
};

use super::{Before, BillDate, LoanInterest, LoanPayment, LoanRow, Workable};

const ON: &str = "2027-01-05";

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

/// Every order of `count` payments.
fn orders(count: usize) -> Vec<Vec<usize>> {
	let mut found = vec![Vec::new()];
	for next in 0..count {
		let longer = found.iter().flat_map(|order: &Vec<usize>| {
			(0..=order.len()).map(|at| {
				let mut order = order.clone();
				order.insert(at, next);
				order
			})
		});
		found = longer.collect();
	}
	found
}

/// INT-4.2: once a second bill pays on a day, a payment never changes what those
/// before it covered, in whatever order they are entered. Extra principal, for
/// no bill or for its own, never covers anything beside another bill's interest.
#[test]
fn a_payment_changes_nothing_the_ones_before_it_covered() {
	let bills: [&[(&str, i64)]; 6] = [
		&[("home", 204_000), ("second", 100_000)],
		&[("home", 100_000), ("second", 100_000)],
		&[("home", 204_000), ("second", 20_000)],
		&[("home", 60_000), ("home", 144_000), ("second", 20_000)],
		&[("home", 150_000), ("home", 54_000), ("second", 20_000)],
		&[("home", 60_000), ("home", 144_000)],
	];
	for method in [LoanMethod::Monthly, LoanMethod::Daily365] {
		for bills in bills {
			for extra in [(0, 50_000), (10_000, 40_000), (10_000, 0)] {
				for extra_bill in [None, Some("extra")] {
					for order in orders(bills.len() + 1) {
						let case =
							format!("{method:?} {bills:?} {extra:?} {extra_bill:?} {order:?}");
						enters_in_order(method, bills, (extra, extra_bill), &order, &case);
					}
				}
			}
		}
	}
}

fn enters_in_order(
	method: LoanMethod,
	bills: &[(&str, i64)],
	((interest, principal), extra_bill): ((i64, i64), Option<&str>),
	order: &[usize],
	case: &str,
) {
	let mut loan = loan(method);
	let mut without_extra = loan.clone();
	let mut paid_by = BTreeSet::new();
	for which in order {
		let bill = bills.get(*which);
		let mut paid = bill.map_or_else(
			|| payment(extra_bill, false),
			|(bill, _)| payment(Some(bill), *bill == "home"),
		);
		let (interest, principal) = bill.map_or((interest, principal), |(_, total)| {
			let due = |loan: &LoanInterest| loan.due_with(&paid).unwrap().unwrap().minor();
			let filled = due(&loan);
			assert_eq!(filled, due(&without_extra), "{case}");
			(filled.min(*total), total - filled.min(*total))
		});
		paid.interest = cents(interest);
		paid.principal = cents(principal);
		paid.total = cents(interest + principal);
		paid.order = loan.payments.len() as f64;
		paid_by.extend(paid.bill.clone());

		let mut on_its_own = without_extra.walk(day(ON)).unwrap();
		if interest > 0 {
			on_its_own.pay_day(&[&paid]).unwrap();
		}
		let on_its_own = format!("{:?}", on_its_own.covered);
		if interest > 0 {
			without_extra.payments.push(paid.clone());
		}
		loan.payments.push(paid);
		if paid_by.len() > 1 {
			let all = loan.walk(day(ON)).unwrap();
			assert_eq!(format!("{:?}", all.covered), on_its_own, "{case}");
		}
	}
}

/// INT-4.2: beside another bill's interest, one payment of a bill entered as its
/// interest and its principal leaves what the lender's figure is short by owed.
#[test]
fn a_bill_entered_in_two_beside_another_leaves_a_small_difference_owed() {
	for (parts, february) in [
		(&[(92_490, 111_510)][..], 112_500),
		(&[(92_490, 0), (0, 111_510)], 112_510),
	] {
		let mut loan = loan(LoanMethod::Monthly);
		let second = ("second", (20_000, 0));
		let home = parts.iter().map(|part| ("home", *part));
		for (bill, (interest, principal)) in [second].into_iter().chain(home) {
			let order = loan.payments.len() as f64;
			loan.payments.push(LoanPayment {
				order,
				interest: cents(interest),
				principal: cents(principal),
				total: cents(interest + principal),
				..payment(Some(bill), false)
			});
		}
		let next = LoanPayment {
			on: day("2027-02-01"),
			..payment(None, false)
		};
		assert_eq!(loan.due_with(&next).unwrap(), Ok(cents(february)));
	}
}
