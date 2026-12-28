use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, AccountInterest, AccountKind, AccountLabel, AccountMeta, AccountMetaRow,
	AccountRate, AddedInterest, BudgetData, CivilDate, CoreError, InterestKind, InterestSpan,
	LoanMethod, LoanTerms, Money, RateBasis, Row, SpanReason, day_after, day_before,
	interest_day_from, interest_day_until,
};
use veritas_rules::{LinkedRows, LoanBill, LoanFacts};

use super::spans::{
	Removed, covers_since, from_lent, inside, let_go, moved_start, spans_after, start_after,
	took_before, without_interest,
};
use super::{
	invalid, put_period, put_rate, put_settings, put_span, remove_rate, remove_span, stranded,
	words,
};
use crate::accounts::live_account;
use crate::loans::checked_terms;

/// Everything Loan details asks, as it is now or as the person left it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanDetails {
	/// The rate the loan has whenever its interest is building.
	pub rate_e8: Option<i64>,
	pub paying: Paying,
	pub payment: Option<Money>,
	pub payment_day: Option<u8>,
	pub lender: Option<String>,
	pub method: LoanMethod,
	pub check_months: Option<u8>,
	pub last_payment: Option<CivilDate>,
	/// When a monthly loan nothing was paid to yet has its first payment due.
	pub first_due: Option<CivilDate>,
	/// Interest unpaid when the last payment was made.
	pub unpaid: Option<Money>,
	pub bill: BillSwitch,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Paying {
	/// `first_payment` is needed when it wasn't being paid until now.
	Yes { first_payment: Option<CivilDate> },
	No {
		since: CivilDate,
		interest: StillBuilding,
		added: ChargedOnAdded,
	},
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StillBuilding {
	Yes,
	No { again: Option<CivilDate> },
}

/// When interest we add is charged interest itself (INT-4.6).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChargedOnAdded {
	NotYet,
	From(CivilDate),
	AsAdded,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum BillSwitch {
	#[default]
	Leave,
	Pause,
	Resume,
}

/// The form as it opens.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanForm {
	pub details: LoanDetails,
	/// Its interest is being kept track of.
	pub tracked: bool,
	/// `last_payment` is a payment in its register.
	pub paid_in_register: bool,
	pub bill: Option<LoanBill>,
	/// What Not right now starts with.
	pub since: CivilDate,
}

/// What saving the form writes and what it does to interest already added.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LoanChange {
	pub rows: Vec<Row>,
	/// The last day interest is added through, when payments start again.
	pub adds_through: Option<CivilDate>,
	pub removed: Removed,
}

struct Current<'a> {
	data: &'a BudgetData,
	account: &'a AccountId,
	meta: AccountMeta,
	settings: Option<&'a AccountInterest>,
	/// The stretch it isn't being paid in now.
	open: Option<&'a InterestSpan>,
	facts: LoanFacts,
	today: CivilDate,
}

/// ST-11.10's label says how a loan's interest builds unless the person did.
pub(super) fn usual_method(meta: &AccountMeta) -> LoanMethod {
	match meta.label.as_deref().and_then(AccountLabel::from_code) {
		Some(AccountLabel::Mortgage) => LoanMethod::Monthly,
		Some(AccountLabel::StudentLoan) => LoanMethod::Daily36525,
		_ => LoanMethod::Daily365,
	}
}

pub(super) fn charged_on_added(
	settings: Option<&AccountInterest>,
	span: &InterestSpan,
) -> ChargedOnAdded {
	let as_added = settings.is_some_and(|settings| {
		matches!(
			settings.kind,
			InterestKind::Loan {
				added: AddedInterest::Capitalizing,
				..
			}
		)
	});
	match span.capitalizes_on {
		_ if as_added => ChargedOnAdded::AsAdded,
		Some(date) => ChargedOnAdded::From(date),
		None => ChargedOnAdded::NotYet,
	}
}

pub(super) fn check_loan(data: &BudgetData, account: &AccountId) -> Result<AccountMeta, CoreError> {
	let found = live_account(data, account)?;
	crate::wallet::refuse_card(data, account, crate::wallet::NO_LOAN_DETAILS)?;
	if found.closed {
		return Err(invalid(words::CLOSED));
	}
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	if !found.off_budget {
		return Err(invalid(words::BUDGET_LOAN));
	}
	if meta.kind == Some(AccountKind::Asset) {
		return Err(invalid(words::NOT_LOAN));
	}
	if crate::valuations::has_valuations(data, account) {
		return Err(invalid(words::VALUED));
	}
	Ok(meta)
}

impl<'a> Current<'a> {
	fn new(
		data: &'a BudgetData,
		account: &'a AccountId,
		today: CivilDate,
	) -> Result<Self, CoreError> {
		let meta = check_loan(data, account)?;
		Ok(Current {
			data,
			account,
			meta,
			settings: data
				.tracked_interest(account)
				.filter(|settings| settings.is_loan()),
			open: data
				.spans_of(account)
				.find(|span| span.reason == SpanReason::NotPaying && span.until.is_none()),
			facts: LoanFacts::new(&LinkedRows::new(data), account, today)?,
			today,
		})
	}

	fn rates(&self) -> impl Iterator<Item = &'a AccountRate> {
		self.data.rates_of(self.account)
	}

	/// The 0% rate that says its interest isn't building (INT-4.10).
	fn stopped(&self) -> Option<&'a AccountRate> {
		self.open?;
		self.data
			.rate_entry_on(self.account, self.today)
			.filter(|rate| rate.rate_e8 == 0)
	}

	/// The rate that starts its interest again.
	fn restarts(&self) -> Option<&'a AccountRate> {
		let stopped = self.stopped()?;
		self.rates()
			.find(|rate| rate.from > stopped.from && rate.rate_e8 > 0)
	}

	/// The last rate above 0% before a day.
	fn rate_before(&self, day: Option<CivilDate>) -> Option<&'a AccountRate> {
		self.rates()
			.filter(|rate| rate.from < day && rate.rate_e8 > 0)
			.last()
	}

	fn rate(&self) -> Option<i64> {
		let rate = match self.stopped() {
			Some(stopped) => self
				.restarts()
				.or_else(|| self.rate_before(stopped.from))
				.or(Some(stopped)),
			None => self
				.data
				.rate_entry_on(self.account, self.today)
				.or_else(|| self.rates().next()),
		};
		rate.map(|rate| rate.rate_e8)
	}

	fn method(&self) -> LoanMethod {
		self.settings
			.and_then(AccountInterest::loan_method)
			.unwrap_or_else(|| usual_method(&self.meta))
	}

	/// The last payment, and a first due date when there is none.
	fn last_payment(&self) -> Result<(Option<CivilDate>, Option<CivilDate>), CoreError> {
		let given = self.settings.and_then(|settings| settings.last_paid);
		if let Some(paid) = self.facts.last_paid().max(given) {
			return Ok((Some(paid), None));
		}
		if self.method() != LoanMethod::Monthly {
			return Ok((None, None));
		}
		let due = match self.settings {
			Some(settings) => first_due(settings)?,
			None => {
				let day = self.meta.loan_payment_day.unwrap_or(1);
				interest_day_from(day_after(self.today)?, day)?
			}
		};
		Ok((None, Some(due)))
	}

	fn unpaid(&self) -> Result<Option<Money>, CoreError> {
		Ok(match self.facts.left_owing()? {
			Some(left) => Some(left).filter(|left| *left > Money::ZERO),
			None => self.settings.and_then(|settings| settings.unpaid_at_start),
		})
	}

	fn since(&self) -> Result<CivilDate, CoreError> {
		Ok(match self.facts.last_paid() {
			Some(paid) => day_after(paid)?.min(self.today),
			None => self.today,
		})
	}

	fn paying(&self) -> Paying {
		let Some(span) = self.open else {
			return Paying::Yes {
				first_payment: None,
			};
		};
		Paying::No {
			since: span.from,
			interest: if self.stopped().is_some() {
				StillBuilding::No {
					again: self.restarts().and_then(|rate| rate.from),
				}
			} else {
				StillBuilding::Yes
			},
			added: charged_on_added(self.settings, span),
		}
	}

	fn details(&self) -> Result<LoanDetails, CoreError> {
		let (last_payment, first_due) = self.last_payment()?;
		Ok(LoanDetails {
			rate_e8: self.rate(),
			paying: self.paying(),
			payment: self.meta.loan_payment,
			payment_day: self.meta.loan_payment_day,
			lender: self.meta.lender.clone(),
			method: self.method(),
			check_months: self
				.settings
				.map_or(Some(12), |settings| settings.rate_check_months),
			last_payment,
			first_due,
			unpaid: self.unpaid()?,
			bill: BillSwitch::Leave,
		})
	}
}

/// The loan's details as they are, with what a loan nobody set up starts with.
pub fn loan_form(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<LoanForm, CoreError> {
	let current = Current::new(data, account, today)?;
	let details = current.details()?;
	Ok(LoanForm {
		tracked: current.settings.is_some(),
		paid_in_register: details.last_payment.is_some()
			&& details.last_payment == current.facts.last_paid(),
		details,
		since: current.since()?,
		bill: current.facts.bill,
	})
}

/// What saving the form would do. The command writes `rows`.
pub fn save_loan(
	data: &BudgetData,
	account: &AccountId,
	wanted: &LoanDetails,
	today: CivilDate,
) -> Result<LoanChange, CoreError> {
	let current = Current::new(data, account, today)?;
	let before = current.details()?;
	saved(&current, &before, wanted)
}

/// [`save_loan`] with the details as they are but for what `change` does.
pub(crate) fn change_loan(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
	change: impl FnOnce(&mut LoanDetails),
) -> Result<LoanChange, CoreError> {
	let current = Current::new(data, account, today)?;
	let before = current.details()?;
	let mut wanted = before.clone();
	change(&mut wanted);
	saved(&current, &before, &wanted)
}

fn saved(
	current: &Current,
	before: &LoanDetails,
	wanted: &LoanDetails,
) -> Result<LoanChange, CoreError> {
	let terms = checked_terms(&LoanTerms {
		rate_e8: wanted.rate_e8,
		payment: wanted.payment,
		payment_day: wanted.payment_day,
		lender: wanted.lender.clone(),
	})?;
	let mut change = LoanChange {
		rows: bill_rows(current, wanted.bill)?,
		..LoanChange::default()
	};
	let meta = AccountMeta {
		kind: current
			.meta
			.kind
			.or(terms.rate_e8.map(|_| AccountKind::Liability)),
		loan_payment: terms.payment,
		loan_payment_day: terms.payment_day,
		lender: terms.lender,
		..current.meta.clone()
	};
	if meta != current.meta {
		change.rows.push(Row::AccountMeta(AccountMetaRow {
			account: current.account.clone(),
			meta,
		}));
	}
	let Some(rate_e8) = terms.rate_e8 else {
		let rated = current.rates().next().is_some();
		if rated || wanted.paying != before.paying {
			return Err(invalid(words::RATE_FIRST));
		}
		return Ok(change);
	};
	let asked = |date: Option<CivilDate>| date.is_some_and(|date| date > current.today);
	if asked(wanted.last_payment) {
		return Err(invalid(words::DATE_AHEAD));
	}
	let mut moved = None;
	let restart = match wanted.paying {
		Paying::Yes { first_payment } => {
			payments_start(current, wanted, first_payment, &mut change)?
		}
		Paying::No {
			since,
			interest: _,
			added,
		} => {
			moved = payments_stop(current, since, added, &mut change)?;
			None
		}
	};
	let rates = rates(current, wanted, rate_e8, restart);
	change.rows.extend(rate_rows(current, &rates));
	let spans = spans_after(current.data, current.account, &change.rows);
	if let (None, Some(settings)) = (&moved, current.settings) {
		moved = covers_since(current.data, settings, &current.facts, &spans)?;
	}
	if let Some(settings) = settings(current, before, wanted, &rates, moved, &spans)? {
		if new_dates(before, wanted) {
			let waiting = still_waiting(current, &settings, &spans)?;
			change.rows.extend(waiting);
		}
		change.rows.push(put_settings(settings));
	}
	Ok(change)
}

fn new_dates(before: &LoanDetails, wanted: &LoanDetails) -> bool {
	wanted.last_payment != before.last_payment || wanted.first_due != before.first_due
}

/// Added interest nobody answered from before a last payment the person gives
/// keeps waiting at what it came to, since nothing after it counts its days.
fn still_waiting(
	current: &Current,
	after: &AccountInterest,
	spans: &[InterestSpan],
) -> Result<Vec<Row>, CoreError> {
	let waiting = current
		.facts
		.waiting_before(after.accrue_from, current.account)?;
	let waiting = waiting.into_iter();
	Ok(waiting
		.filter(|period| inside(spans, period.end))
		.map(put_period)
		.collect())
}

fn bill_rows(current: &Current, switch: BillSwitch) -> Result<Vec<Row>, CoreError> {
	let bill = current.facts.bill.as_ref();
	match (switch, bill) {
		(BillSwitch::Pause, Some(bill)) if !bill.paused => {
			crate::bills::end_bill(current.data, &bill.id, true)
		}
		(BillSwitch::Resume, Some(bill)) if bill.paused => {
			crate::bills::resume_bill(current.data, &bill.id, current.today)
		}
		_ => Ok(Vec::new()),
	}
}

/// Ends the stretch it wasn't paid in (INT-4.1f). Returns the first day
/// interest builds toward payments again.
fn payments_start(
	current: &Current,
	wanted: &LoanDetails,
	first_payment: Option<CivilDate>,
	change: &mut LoanChange,
) -> Result<Option<CivilDate>, CoreError> {
	let Some(span) = current.open else {
		return Ok(None);
	};
	let first = first_payment.ok_or_else(|| invalid(words::FIRST_PAYMENT))?;
	if first < span.from {
		return Err(invalid(words::FIRST_PAYMENT_EARLY));
	}
	let mut until = day_before(first)?;
	if first > current.today {
		until = interest_day_until(until, interest_day(current, wanted))?;
	}
	let ends = until >= span.from;
	change.removed = let_go(current.data, current.account, |period| {
		span.covers(period.end) && (!ends || period.end > until)
	})?;
	// The first payment is all principal, since the added interest covers it.
	change.removed.payments = without_interest(&current.facts, |on| {
		span.covers(on) && on > first && (!ends || on > until)
	});
	change.rows.extend(change.removed.rows.clone());
	if !ends {
		change.rows.push(remove_span(span));
		return Ok(Some(span.from));
	}
	change.rows.push(put_span(InterestSpan {
		until: Some(until),
		asked_paying: true,
		..span.clone()
	}));
	let recorded = current
		.data
		.periods_of(current.account)
		.any(|period| period.end == until);
	let builds = current
		.data
		.rate_on(current.account, until)
		.is_some_and(|rate| rate > 0);
	change.adds_through = (builds && !recorded).then_some(until);
	Ok(Some(day_after(until)?))
}

/// Starts a stretch it isn't paid in, or changes the one it is in. Returns
/// its settings when that moves the day its interest counts from.
fn payments_stop(
	current: &Current,
	since: CivilDate,
	added: ChargedOnAdded,
	change: &mut LoanChange,
) -> Result<Option<AccountInterest>, CoreError> {
	if since > current.today {
		return Err(invalid(words::DATE_AHEAD));
	}
	// A stretch that ended the day before goes on, so it stays one.
	let goes_on = |span: &&InterestSpan| {
		let next = span.until.and_then(|until| day_after(until).ok());
		span.reason == SpanReason::NotPaying
			&& span.from <= since
			&& next.is_some_and(|next| since <= next)
	};
	let spans = || current.data.spans_of(current.account);
	let old = current.open.or_else(|| spans().find(goes_on));
	let from = match old {
		Some(span) if span.until.is_some() => span.from,
		_ => since,
	};
	if spans().any(|span| Some(span) != old && span.until.is_none_or(|until| until >= from)) {
		return Err(invalid(words::STRETCH_OVERLAPS));
	}
	if current.facts.interest_paid_in(from, None).is_some() {
		return Err(invalid(words::INTEREST_PAID_INSIDE));
	}
	let capitalizes_on = match added {
		ChargedOnAdded::From(date) if date <= from => {
			return Err(invalid(words::CHARGED_FROM_EARLY));
		}
		ChargedOnAdded::From(date) => Some(date),
		ChargedOnAdded::NotYet | ChargedOnAdded::AsAdded => None,
	};
	let span = InterestSpan {
		account: current.account.clone(),
		from,
		until: None,
		capitalizes_on,
		reason: SpanReason::NotPaying,
		asked_paying: old.is_some_and(|span| span.from == from && span.asked_paying),
	};
	if old == Some(&span) {
		return Ok(None);
	}
	if let Some(old) = old.filter(|old| old.from != from) {
		let took = took_before(current.data, &current.facts, Some(old), &span);
		change.rows.push(remove_span(old));
		change.removed = let_go(current.data, current.account, |period| {
			old.covers(period.end) && period.start < from || took.contains(&period.end)
		})?;
		change.removed.payments =
			without_interest(&current.facts, |on| old.covers(on) && on < from);
		change.rows.extend(change.removed.rows.clone());
	}
	change.rows.extend(stranded(current.data, current.account));
	change.rows.push(put_span(span));
	match current.settings {
		Some(settings) => moved_start(current.data, settings, &current.facts, old, from),
		None => Ok(None),
	}
}

/// The day of the month its interest is added on and, for a monthly loan, due.
fn interest_day(current: &Current, wanted: &LoanDetails) -> u8 {
	if wanted.method != LoanMethod::Monthly {
		return 31;
	}
	let day_of = |date: Option<CivilDate>| date.and_then(|date| u8::try_from(date.day()).ok());
	let stored = current
		.settings
		.filter(|settings| settings.loan_method() == Some(LoanMethod::Monthly))
		.map(|settings| settings.interest_day);
	wanted
		.payment_day
		.or(stored)
		.or_else(|| day_of(wanted.first_due))
		.or_else(|| day_of(wanted.last_payment))
		.unwrap_or(1)
}

type Rates = BTreeMap<Option<CivilDate>, AccountRate>;

/// The rate history with the form's answer in it. A changed rate corrects the
/// one in effect, and "not building" is a rate of 0% from the day payments
/// stopped (INT-4.10).
fn rates(
	current: &Current,
	wanted: &LoanDetails,
	rate_e8: i64,
	restart: Option<CivilDate>,
) -> Rates {
	let mut rates: Rates = current
		.rates()
		.map(|rate| (rate.from, rate.clone()))
		.collect();
	let put = |rates: &mut Rates, from: Option<CivilDate>, rate_e8: i64| {
		let waives = rates
			.range(..=from)
			.next_back()
			.is_some_and(|(_, rate)| rate.waives_unpaid);
		rates.insert(
			from,
			AccountRate {
				account: current.account.clone(),
				from,
				rate_e8,
				basis: RateBasis::Nominal,
				waives_unpaid: waives && wanted.method != LoanMethod::Monthly,
			},
		);
	};
	let stopped = current.stopped();
	if let Paying::No {
		since,
		interest: StillBuilding::No { again },
		..
	} = wanted.paying
	{
		if let Some(stopped) = stopped.filter(|rate| rate.from.is_some()) {
			rates.remove(&stopped.from);
		}
		rates.retain(|from, _| {
			*from < Some(since) || again.is_some_and(|again| *from >= Some(again))
		});
		let before = rates
			.range(..Some(since))
			.rfind(|(_, rate)| rate.rate_e8 > 0)
			.map(|(from, _)| *from);
		match again {
			Some(again) => put(&mut rates, Some(again), rate_e8),
			None if before.is_some() && current.rate() != Some(rate_e8) => {
				put(&mut rates, before.flatten(), rate_e8);
			}
			None => {}
		}
		if before.is_none() {
			put(&mut rates, None, rate_e8);
		}
		put(&mut rates, Some(since), 0);
		return rates;
	}
	if let Some(stopped) = stopped {
		match restart {
			Some(restart) => {
				if current.restarts().is_none() && rate_e8 > 0 {
					put(&mut rates, Some(restart), rate_e8);
				}
			}
			None => {
				rates.remove(&stopped.from);
				if rates.range(..=Some(current.today)).next().is_none() {
					put(&mut rates, None, rate_e8);
				}
			}
		}
	}
	let in_effect = rates
		.range(..=Some(current.today))
		.next_back()
		.or_else(|| rates.iter().next())
		.map(|(from, rate)| (*from, rate.rate_e8));
	match in_effect {
		None => put(&mut rates, None, rate_e8),
		Some((_, now)) if now == rate_e8 || restart.is_some() && stopped.is_some() => {}
		Some((from, _)) => put(&mut rates, from, rate_e8),
	}
	rates
}

fn rate_rows(current: &Current, after: &Rates) -> Vec<Row> {
	let gone = current
		.rates()
		.filter(|rate| !after.contains_key(&rate.from))
		.map(remove_rate);
	let changed = after
		.values()
		.filter(|rate| current.data.account_rates.get(&rate.key()) != Some(rate))
		.cloned()
		.map(put_rate);
	gone.chain(changed).collect()
}

fn settings(
	current: &Current,
	before: &LoanDetails,
	wanted: &LoanDetails,
	rates: &Rates,
	moved: Option<AccountInterest>,
	spans: &[InterestSpan],
) -> Result<Option<AccountInterest>, CoreError> {
	if wanted.unpaid.is_some_and(Money::is_negative) {
		return Err(invalid(words::UNPAID_BELOW_ZERO));
	}
	let day = interest_day(current, wanted);
	let old = current.settings;
	let stopped = matches!(
		wanted.paying,
		Paying::No {
			interest: StillBuilding::No { again: None },
			..
		}
	);
	let check_months = match wanted.check_months {
		None | Some(12) if stopped => Some(6),
		months => months,
	};
	let added = match wanted.paying {
		Paying::No {
			added: ChargedOnAdded::AsAdded,
			..
		} => AddedInterest::Capitalizing,
		Paying::No { .. } => AddedInterest::Simple,
		Paying::Yes { .. } => match old.map(|settings| &settings.kind) {
			Some(InterestKind::Loan { added, .. }) => *added,
			_ => AddedInterest::Simple,
		},
	};
	let rates_changed = old.is_none() || {
		let known: Vec<_> = current.rates().collect();
		!known.into_iter().eq(rates.values())
	};
	let base = moved.or_else(|| old.cloned()).unwrap_or(AccountInterest {
		account: current.account.clone(),
		active: true,
		kind: InterestKind::Loan {
			method: wanted.method,
			added,
		},
		interest_day: day,
		accrue_from: current.today,
		periods_from: current.today,
		unpaid_at_start: None,
		unpaid_asked_on: None,
		rate_check_months: None,
		rate_confirmed_on: None,
		remind_on: None,
		known_balance: None,
		earlier_balance: None,
		last_paid: None,
		first_due: None,
		left_unpaid: None,
	});
	let mut after = AccountInterest {
		kind: InterestKind::Loan {
			method: wanted.method,
			added,
		},
		interest_day: day,
		rate_check_months: check_months,
		..base.clone()
	};
	let unpaid = wanted.unpaid.filter(|unpaid| *unpaid != Money::ZERO);
	if old.is_none() || new_dates(before, wanted) {
		after.last_paid = paid_before(current, wanted)?;
		after.accrue_from = starts(current, wanted, after.last_paid, day, spans)?;
		after.first_due = (after.last_paid.is_none()
			&& wanted.method == LoanMethod::Monthly
			&& matches!(wanted.paying, Paying::Yes { .. }))
		.then(|| interest_day_from(after.accrue_from, day))
		.transpose()?;
		after.unpaid_at_start = unpaid;
		after.left_unpaid = None;
	} else {
		if base.loan_method() != Some(wanted.method) || base.interest_day != day {
			(after.accrue_from, after.first_due) = built_from(current, &base, wanted, day, spans)?;
		}
		if wanted.unpaid != before.unpaid {
			match (current.facts.left_owing()?, current.facts.last_paid()) {
				(Some(_), Some(paid)) => {
					after.left_unpaid = Some((paid, unpaid.unwrap_or(Money::ZERO)));
				}
				_ => after.unpaid_at_start = unpaid,
			}
		}
	}
	after.periods_from = after.accrue_from;
	if rates_changed {
		after.rate_confirmed_on = Some(current.today);
		after.remind_on = None;
		after.known_balance = None;
		after.earlier_balance = None;
	}
	if matches!(wanted.paying, Paying::No { .. }) && current.open.is_none() {
		after.unpaid_asked_on = Some(current.today);
	}
	Ok(Some(after).filter(|after| old != Some(after)))
}

fn first_due(settings: &AccountInterest) -> Result<CivilDate, CoreError> {
	interest_day_from(settings.accrue_from, settings.interest_day)
}

/// The last payment its interest is counted from. One inside a stretch it
/// isn't being paid in covers no interest, unless the person says what was
/// unpaid then.
fn paid_before(current: &Current, wanted: &LoanDetails) -> Result<Option<CivilDate>, CoreError> {
	let paid = wanted.last_payment;
	match wanted.paying {
		Paying::No { since, .. }
			if paid >= Some(since)
				&& paid == current.facts.last_paid()
				&& wanted.unpaid.is_none() =>
		{
			Ok(current.facts.paid_by(day_before(since)?))
		}
		_ => Ok(paid),
	}
}

/// INT-11.1: the first day whose interest no payment has covered.
fn starts(
	current: &Current,
	wanted: &LoanDetails,
	last_paid: Option<CivilDate>,
	day: u8,
	spans: &[InterestSpan],
) -> Result<CivilDate, CoreError> {
	let monthly = wanted.method == LoanMethod::Monthly;
	if let Some(paid) = last_paid {
		return start_after(
			&current.facts,
			paid,
			wanted.method,
			day,
			inside(spans, paid),
		);
	}
	if let Paying::No { since, .. } = wanted.paying {
		return Ok(since);
	}
	if !monthly {
		return Ok(current.facts.opened().unwrap_or(current.today));
	}
	let due = match wanted.first_due {
		Some(due) => due,
		None => interest_day_from(day_after(current.today)?, day)?,
	};
	due_on(due, day)
}

/// The first day of the month that ends on the due date nearest before `due`
/// or on it.
fn due_on(due: CivilDate, day: u8) -> Result<CivilDate, CoreError> {
	day_after(interest_day_until(day_before(due)?, day)?)
}

/// The same after a change to how its interest builds, as if it had been so
/// from the start, with the first due date it keeps.
fn built_from(
	current: &Current,
	was: &AccountInterest,
	wanted: &LoanDetails,
	day: u8,
	spans: &[InterestSpan],
) -> Result<(CivilDate, Option<CivilDate>), CoreError> {
	let start = was.accrue_from;
	if let Some(paid) = was.last_paid {
		let start = start_after(
			&current.facts,
			paid,
			wanted.method,
			day,
			inside(spans, paid),
		)?;
		return Ok((start, None));
	}
	let lent = current.facts.opened().unwrap_or(start);
	if let Some(due) = was.first_due {
		if wanted.method != LoanMethod::Monthly {
			let (_, usual) = from_lent(lent, LoanMethod::Monthly, was.interest_day)?;
			return Ok((lent, (usual != Some(due)).then_some(due)));
		}
		let month = CivilDate::new(due.year(), due.month(), 1)?;
		return Ok((due_on(interest_day_from(month, day)?, day)?, Some(due)));
	}
	let in_stretch = spans.iter().any(|span| span.from == start);
	if in_stretch || start != lent || was.loan_method() == Some(LoanMethod::Monthly) {
		return Ok((start, None));
	}
	from_lent(lent, wanted.method, day)
}
