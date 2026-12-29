use veritas_domain::{
	AccountId, AccountInterest, AccountRate, AddedInterest, CategoryId, CivilDate, HeldDays,
	InterestKind, InterestPeriod, InterestSpan, LoanMethod, Money, PaidEvery, PeriodStatus,
	Posting, RateBasis, Row, SavingsCompounding, SpanReason, TransactionId, UnpaidFigure,
	UnpaidFigureId,
};

fn day(month: u32, day: u32) -> CivilDate {
	CivilDate::new(2027, month, day).unwrap()
}

fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

/// A savings account and a loan with every interest field set.
pub fn interest_rows(
	savings: &AccountId,
	loan: &AccountId,
	category: &CategoryId,
	booked: &TransactionId,
) -> Vec<Row> {
	let settings = AccountInterest {
		account: savings.clone(),
		active: true,
		kind: InterestKind::Savings {
			posting: Posting::Auto,
			paid_every: PaidEvery::Quarter,
			compounding: SavingsCompounding::WhenPaid,
			category: Some(category.clone()),
		},
		interest_day: 31,
		accrue_from: day(1, 1),
		periods_from: day(2, 1),
		unpaid_at_start: None,
		unpaid_asked_on: None,
		rate_check_months: None,
		rate_confirmed_on: None,
		remind_on: Some(day(3, 1)),
		known_balance: Some((day(2, 1), cents(1_000_000))),
		earlier_balance: Some((day(1, 1), cents(990_000))),
		last_paid: None,
		first_due: None,
		included_through: None,
		set_up_paid: None,
		left_unpaid: None,
	};
	let borrowed = AccountInterest {
		account: loan.clone(),
		active: false,
		kind: InterestKind::Loan {
			method: LoanMethod::Daily36525,
			added: AddedInterest::Capitalizing,
		},
		interest_day: 15,
		unpaid_at_start: Some(cents(2_315)),
		unpaid_asked_on: Some(day(4, 11)),
		rate_check_months: Some(12),
		rate_confirmed_on: Some(day(1, 2)),
		remind_on: None,
		known_balance: None,
		earlier_balance: None,
		last_paid: Some(day(1, 1)),
		first_due: Some(day(2, 1)),
		included_through: Some(day(1, 25)),
		set_up_paid: Some(day(1, 20)),
		left_unpaid: Some((day(4, 10), cents(1_250))),
		..settings.clone()
	};
	let rates = [
		AccountRate::first(savings.clone(), 4_625_000),
		AccountRate {
			from: Some(day(3, 1)),
			basis: RateBasis::Apy,
			waives_unpaid: true,
			..AccountRate::first(savings.clone(), 4_400_000)
		},
	];
	let span = InterestSpan {
		account: loan.clone(),
		from: day(1, 1),
		until: Some(day(6, 30)),
		capitalizes_on: Some(day(7, 1)),
		reason: SpanReason::WholeTransfers,
		asked_paying: true,
	};
	let waiting = InterestPeriod {
		account: savings.clone(),
		start: day(2, 1),
		end: day(2, 28),
		status: PeriodStatus::Held,
		transaction: None,
		computed: None,
		holds: None,
		took_unpaid: None,
	};
	let answered = InterestPeriod {
		start: day(1, 1),
		end: day(1, 31),
		status: PeriodStatus::Booked,
		transaction: Some(booked.clone()),
		computed: Some(cents(3_664)),
		holds: Some(HeldDays {
			from: day(1, 1),
			through: day(1, 31),
		}),
		took_unpaid: Some(cents(940)),
		..waiting.clone()
	};
	let typed = UnpaidFigure {
		id: UnpaidFigureId::new("typed"),
		account: loan.clone(),
		never_paid: true,
		day: day(4, 10),
		figure: cents(9_000),
		status: PeriodStatus::Booked,
		computed: Some(cents(-940)),
		transaction: Some(booked.clone()),
	};
	let covered = UnpaidFigure {
		id: UnpaidFigureId::new("covered"),
		never_paid: false,
		figure: cents(0),
		computed: Some(cents(0)),
		transaction: None,
		..typed.clone()
	};
	let mut rows = vec![
		Row::UnpaidFigure(typed.into()),
		Row::UnpaidFigure(covered.into()),
		Row::AccountInterest(settings.into()),
		Row::AccountInterest(borrowed.into()),
		Row::InterestSpan(span.into()),
		Row::InterestPeriod(waiting.into()),
		Row::InterestPeriod(answered.into()),
	];
	rows.extend(rates.map(|rate| Row::AccountRate(rate.into())));
	rows
}
