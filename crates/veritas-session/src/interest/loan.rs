use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountInterest, AccountKind, AccountLabel, AccountMeta, AccountMetaRow,
	AccountRate, AddedInterest, BudgetData, CivilDate, CoreError, InterestKind, InterestPeriod,
	InterestSpan, LoanMethod, LoanTerms, Money, PeriodStatus, RateBasis, Row, SpanReason,
	day_after, day_before, interest_day_from, interest_day_until,
};
use veritas_rules::{LeftUnpaid, LinkedRows, LoanBill, LoanFacts, month_rated_on};

use super::cut::{Cut, Cuts, cut, has_own_figure};
use super::redo::{Reworked, Setups, Stays, Typed, is_ours, ours};
use super::spans::{
	Removed, begin_before, covers_first_due, first_due_after, from_first_due, inside, let_go,
	moved_start, never_paid_start, paid_none, rebuilt, removed_ends, spans_after, start_after,
	start_after_earlier, start_included, start_inside, without_interest,
};
use super::unpaid::Figures;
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
	/// Interest unpaid just after the last payment, with what is in the balance
	/// already.
	pub unpaid: Option<Money>,
	/// The balance it was added with has its unpaid interest in it.
	pub balance_includes: bool,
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
	pub in_balance: InBalance,
}

/// What the balance says about `LoanDetails::unpaid`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InBalance {
	/// What the entries in the register still hold of it.
	pub interest: Money,
	/// How much more the loan holds than a figure the person typed, which saving
	/// won't lower.
	pub more: Option<Money>,
	/// How much more they typed than the loan holds, and the date of the entry of
	/// theirs that has another amount.
	pub short: Option<(Money, CivilDate)>,
	/// The day `unpaid` is about.
	pub about: Option<CivilDate>,
	/// The day `unpaid` is about on a loan never paid, instead of its last
	/// payment.
	pub never_paid: Option<CivilDate>,
}

/// What saving the form writes and what it does to interest already added.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LoanChange {
	pub rows: Vec<Row>,
	/// The last day interest is added through, when payments start again.
	pub adds_through: Option<CivilDate>,
	/// The unpaid figure the person typed. `None` when it is the one the form
	/// opened with.
	pub said_unpaid: Option<Money>,
	pub removed: Removed,
	pub reworked: Vec<Reworked>,
	pub stays: Vec<Stays>,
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
			Some(settings) => self.first_due(settings)?,
			None => {
				let day = self.meta.loan_payment_day.unwrap_or(1);
				interest_day_from(day_after(self.today)?, day)?
			}
		};
		Ok((None, Some(due)))
	}

	fn first_due(&self, settings: &AccountInterest) -> Result<CivilDate, CoreError> {
		let day = settings.interest_day;
		let start = match (settings.first_due, self.facts.opened()) {
			(Some(due), Some(lent)) => from_first_due(due, lent, LoanMethod::Monthly, day)?,
			_ => settings.accrue_from,
		};
		interest_day_from(start, day)
	}

	fn unpaid(&self) -> Result<Option<LeftUnpaid>, CoreError> {
		self.facts.left_unpaid(self.last_payment()?.0)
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
			unpaid: self
				.unpaid()?
				.map(|left| left.all)
				.filter(|left| *left > Money::ZERO),
			balance_includes: self
				.settings
				.is_some_and(|settings| settings.included_through.is_some()),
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
	loan_form_with(data, account, None, today)
}

/// `said` is what the person typed as unpaid.
fn loan_form_with(
	data: &BudgetData,
	account: &AccountId,
	said: Option<Money>,
	today: CivilDate,
) -> Result<LoanForm, CoreError> {
	let current = Current::new(data, account, today)?;
	let details = current.details()?;
	let left = current.unpaid()?;
	Ok(LoanForm {
		tracked: current.settings.is_some(),
		paid_in_register: details.last_payment.is_some()
			&& details.last_payment == current.facts.last_paid(),
		since: current.since()?,
		in_balance: in_balance(data, left, (details.last_payment, said))?,
		details,
		bill: current.facts.bill,
	})
}

fn in_balance(
	data: &BudgetData,
	left: Option<LeftUnpaid>,
	(last_payment, said): (Option<CivilDate>, Option<Money>),
) -> Result<InBalance, CoreError> {
	let Some(left) = left else {
		return Ok(InBalance {
			about: last_payment,
			..InBalance::default()
		});
	};
	let said = said.map(|said| data.format.smallest_unit().round(said));
	let above = |one: Money, other: Money| -> Result<Option<Money>, CoreError> {
		Ok(Some(one.checked_sub(other)?).filter(|more| *more > Money::ZERO))
	};
	let more = said.map(|said| above(left.all, said)).transpose()?;
	let short = said.map(|said| above(said, left.all)).transpose()?;
	Ok(InBalance {
		interest: left.added,
		more: more.flatten(),
		short: short.flatten().zip(left.kept),
		about: Some(left.on),
		never_paid: last_payment.is_none().then_some(left.on),
	})
}

/// [`LoanForm::in_balance`] once a save writes its rows, but for what is in the
/// balance, which is what it has now. `said` is [`LoanChange::said_unpaid`].
pub fn in_balance_after(
	data: &BudgetData,
	account: &AccountId,
	rows: &[Row],
	said: Option<Money>,
	today: CivilDate,
) -> Result<InBalance, CoreError> {
	let after = crate::writes::applied(data, rows);
	let form = loan_form_with(&after, account, said, today)?;
	let current = Current::new(data, account, today)?;
	let left = current.facts.left_unpaid(form.details.last_payment)?;
	Ok(InBalance {
		interest: left.map_or(Money::ZERO, |left| left.added),
		..form.in_balance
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
	if wanted.unpaid.is_some_and(Money::is_negative) {
		return Err(invalid(words::UNPAID_BELOW_ZERO));
	}
	let typed = wanted.unpaid.unwrap_or(Money::ZERO);
	let typed = Some(typed).filter(|typed| *typed != before.unpaid.unwrap_or(Money::ZERO));
	let mut change = LoanChange {
		said_unpaid: typed,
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
	refuse_before_register(current, wanted.last_payment)?;
	let as_it_was = rates(current, before, rate_e8, None);
	let corrected = rate_rows(current, &as_it_was);
	let mut ours = ours(current.data, current.account, current.today, &corrected)?;
	let mut cut_ends = BTreeSet::new();
	let (restart, since) = match wanted.paying {
		Paying::Yes { first_payment } => {
			let (restart, cut) =
				payments_start(current, wanted, (first_payment, &ours), &mut change)?;
			cut_ends = cut;
			(restart, None)
		}
		Paying::No {
			since,
			interest: _,
			added,
		} => (None, payments_stop(current, since, added, &mut change)?),
	};
	let rates = rates(current, wanted, rate_e8, restart);
	change.rows.extend(rate_rows(current, &rates));
	let spans = spans_after(current.data, current.account, &change.rows);
	let moved = match current.settings {
		Some(settings) => {
			let with = AccountInterest {
				included_through: included(current, wanted),
				..settings.clone()
			};
			let put_back = start_included(&with, &current.facts, &spans)?;
			let with = put_back.clone().unwrap_or(with);
			match moved_start(current.data, &with, &current.facts, &spans)? {
				None if settings.included_through > with.included_through => {
					start_inside(&with, &current.facts, &spans)?
				}
				moved => moved.or(put_back),
			}
		}
		None => None,
	};
	let settings = settings(current, before, wanted, &rates, moved, &spans)?;
	if let Some(settings) = &settings {
		if new_dates(before, wanted) {
			let waiting = still_waiting(current, settings, &spans)?;
			change.rows.extend(waiting);
		}
		change.rows.push(put_settings(settings.clone()));
	}
	let start = settings.as_ref().or(current.settings);
	let start = start.map_or(Ok(current.today), AccountInterest::counts_from)?;
	let before_both = match current.settings {
		Some(settings) => start.min(settings.counts_from()?),
		None => start,
	};
	if let Some((old, new)) = &since {
		if let Some(settings) = current.settings {
			let from = Some(new.from).filter(|from| *from > old.from);
			let picks = |period: &InterestPeriod| current.data.is_added_in(period, old);
			let cuts = Cuts::Stretch { from, until: None };
			let part = cut(current.data, settings, before_both, picks, cuts)?;
			cut_ends.extend(change.cut(part)?);
		}
		let charged = Setups::new(current.data, current.account, current.today, &change.rows)
			.still_charges()?;
		// A new last payment leaves what ended before it, and a person's own row
		// across it.
		let is_before = |period: &InterestPeriod| {
			let is_theirs = period.is_settled(start) && has_own_figure(current.data, period);
			new_dates(before, wanted) && (period.end < start || is_theirs)
		};
		let taken = let_go(current.data, current.account, |period| {
			current.data.is_added_in(period, old)
				&& period.start < new.from
				&& !is_before(period)
				&& !cut_ends.contains(&period.end)
				&& !ours.contains(&period.end)
				&& !charged(period)
		})?;
		change.take(taken)?;
	}
	if new_dates(before, wanted) {
		if let Some(settings) = current.settings {
			ours.extend(counted_again(current.data, settings, start)?);
		}
		keep_before(current, start, &mut ours)?;
	}
	if let Some(settings) = &settings {
		if let Some(old) = current.settings
			&& let Some(through) = settings.included_through
			&& old.included_through != settings.included_through
		{
			let gone = removed_ends(&change.rows);
			let picks = |period: &InterestPeriod| {
				period.end < settings.accrue_from
					&& !gone.contains(&period.end)
					&& !cut_ends.contains(&period.end)
			};
			let cuts = Cuts::InBalance(through);
			let part = cut(current.data, old, before_both, picks, cuts)?;
			change.cut(part)?;
		}
		let taken = included_changed(current, settings, &change.rows, &ours)?;
		change.take(taken)?;
		let taken = set_up_differently(current, (before, wanted), settings, &change.rows)?;
		change.take(taken)?;
	}
	let mut figures = Figures::of(current.data, current.account);
	if let Some(after) = settings.as_ref().or(current.settings) {
		figures.follow_payment(&current.facts, before.last_payment, wanted.last_payment);
		if let Some((old, new)) = &since {
			figures.follow_stretch(old, new.from)?;
		}
		let covered = after.set_up_paid.max(after.last_paid);
		let waiting = covered
			.map(|on| current.facts.unpaid_waiting(on))
			.transpose()?;
		figures.keep_waiting(&waiting.unwrap_or_default(), after.last_paid)?;
		if let Some(typed) = typed {
			let last = wanted.last_payment.max(current.facts.last_paid());
			figures.say(typed, last, after)?;
		}
	}
	let (figures, said) = figures.rows();
	change.rows.extend(figures);
	if current.settings.is_some() {
		let typed = Typed {
			said,
			refuses: true,
		};
		let setups = Setups {
			was: &corrected,
			..Setups::new(current.data, current.account, current.today, &change.rows)
		};
		let redone = setups.redo(&removed_ends(&change.rows), &ours, &typed)?;
		change.rows.extend(redone.rows);
		change.removed.join(redone.removed)?;
		change.reworked.extend(redone.reworked);
		change.stays.extend(redone.stays);
	}
	// The first payment after a stretch that ran up to it is all principal,
	// since the added interest covers it.
	let first = match (wanted.paying, current.open) {
		(
			Paying::Yes {
				first_payment: Some(first),
			},
			Some(_),
		) if inside(&spans, day_before(first)?) => Some(first),
		_ => None,
	};
	change.removed.payments = without_interest(
		current.data,
		current.account,
		&change.rows,
		current.today,
		|on| Some(on) != first,
	)?;
	Ok(change)
}

impl From<Vec<Row>> for LoanChange {
	fn from(rows: Vec<Row>) -> Self {
		LoanChange {
			rows,
			..LoanChange::default()
		}
	}
}

impl LoanChange {
	fn cut(&mut self, part: Cut) -> Result<BTreeSet<CivilDate>, CoreError> {
		self.rows.extend(part.rows);
		self.reworked.extend(part.reworked);
		self.stays.extend(part.stays);
		self.take(part.removed)?;
		Ok(part.ends)
	}

	fn take(&mut self, taken: Removed) -> Result<(), CoreError> {
		self.rows.extend(taken.rows.clone());
		self.removed.join(taken)
	}
}

/// The last day whose interest the balance it was added with has.
fn included(current: &Current, wanted: &LoanDetails) -> Option<CivilDate> {
	let known = current
		.settings
		.and_then(|settings| settings.included_through);
	let added_on = current.facts.opened().unwrap_or(current.today);
	wanted.balance_includes.then(|| known.unwrap_or(added_on))
}

/// Takes out what the person answered for whose days change with what the
/// balance includes (INT-4.1g): what was added for those days, and the rest of
/// a month it has part of. Rows from before a start the person gave can't be
/// worked out again, so one that ends before it and isn't wholly in the balance
/// stays.
fn included_changed(
	current: &Current,
	after: &AccountInterest,
	changes: &[Row],
	ours: &BTreeSet<CivilDate>,
) -> Result<Removed, CoreError> {
	let Some(old) = current.settings else {
		return Ok(Removed::default());
	};
	let (was, is) = (old.included_through, after.included_through);
	let Some(through) = was.max(is).filter(|_| was != is) else {
		return Ok(Removed::default());
	};
	let (data, account) = (current.data, current.account);
	let gone = removed_ends(changes);
	let whole = interest_day_until(through, after.interest_day)? == through;
	let next = day_after(through)?;
	let part = |period: &InterestPeriod| {
		let covering = data.spans_of(account).find(|span| span.covers(period.end));
		!whole && period.start == next && covering.is_some_and(|span| span.from < next)
	};
	let settled = |period: &InterestPeriod| {
		let included = is.is_some_and(|_| next >= after.accrue_from);
		period.is_settled(after.accrue_from) && !included
	};
	let takes = |period: &InterestPeriod| {
		let rejected = period.status == PeriodStatus::Rejected;
		let first = period.holds.map_or(period.start, |days| days.from);
		match is {
			Some(_) if rejected => false,
			Some(_) if settled(period) && period.end < after.accrue_from => period.end <= through,
			Some(_) => first.min(period.start) <= through,
			None if period.holds.is_some() => false,
			None => !settled(period) && (part(period) || !rejected && period.start <= through),
		}
	};
	let_go(data, account, |period| {
		!gone.contains(&period.end) && !ours.contains(&period.end) && takes(period)
	})
}

/// Takes out the interest that begins before the start a new method or payment
/// day gives, which is charged from there (INT-11.1).
fn set_up_differently(
	current: &Current,
	(before, wanted): (&LoanDetails, &LoanDetails),
	after: &AccountInterest,
	changes: &[Row],
) -> Result<Removed, CoreError> {
	let builds = |settings: &AccountInterest| (settings.loan_method(), settings.interest_day);
	let old = current.settings.filter(|old| builds(old) != builds(after));
	let Some(old) = old.filter(|_| !new_dates(before, wanted)) else {
		return Ok(Removed::default());
	};
	let gone = removed_ends(changes);
	let ends = begin_before(current.data, (old, after), current.today)?;
	let_go(current.data, current.account, |period| {
		ends.contains(&period.end) && !gone.contains(&period.end) && !is_ours(current.data, period)
	})
}

/// The register's date counts, so a last payment typed before one it has is
/// refused, unless the loan's interest is counted from before that one
/// (INT-11.1).
fn refuse_before_register(current: &Current, typed: Option<CivilDate>) -> Result<(), CoreError> {
	let paid = match current.settings {
		Some(settings) => {
			let started = settings.set_up_paid.max(settings.last_paid);
			let from = settings.counts_from()?;
			current
				.facts
				.paid_by(started.map_or(from, |paid| paid.max(from)))
		}
		None => current.facts.last_paid(),
	};
	match (typed, paid) {
		(Some(typed), Some(paid)) if typed < paid => Err(invalid(words::paid_since(paid))),
		_ => Ok(()),
	}
}

fn new_dates(before: &LoanDetails, wanted: &LoanDetails) -> bool {
	wanted.last_payment != before.last_payment || wanted.first_due != before.first_due
}

/// The last days of our entries from before the day interest counted from, which
/// a new last payment counts again, whole or in part.
fn counted_again(
	data: &BudgetData,
	settings: &AccountInterest,
	start: CivilDate,
) -> Result<Vec<CivilDate>, CoreError> {
	let was = settings.counts_from()?;
	let again = |period: &&InterestPeriod| {
		period.is_settled(was)
			&& period.end >= start
			&& match period.status {
				PeriodStatus::Booked => data.estimate_row(period).is_some(),
				PeriodStatus::Held => true,
				PeriodStatus::Rejected => false,
			}
	};
	let periods = data.periods_of(&settings.account).filter(again);
	Ok(periods.map(|period| period.end).collect())
}

/// A new last payment leaves the interest that ended before the day its
/// interest counts from, and works out again what runs across it, unless that
/// is the person's by now (INT-11.1).
fn keep_before(
	current: &Current,
	start: CivilDate,
	ours: &mut BTreeSet<CivilDate>,
) -> Result<(), CoreError> {
	let was = current.settings.map(AccountInterest::counts_from);
	let moves = was.transpose()? != Some(start);
	for period in current.data.periods_of(current.account) {
		if period.end < start {
			ours.remove(&period.end);
		} else if moves && period.start < start {
			let row = current.data.interest_row(period);
			if let Some(row) = row.filter(|row| row.cleared || row.reconciled) {
				return Err(invalid(words::cleared(row.date)));
			}
		}
	}
	Ok(())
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
		.waiting_before(after.counts_from()?, current.account)?;
	let waiting = waiting.into_iter();
	Ok(waiting
		.filter(|period| Some(period.end) > after.included_through)
		.filter(|period| {
			Some(period.start) > after.included_through || period.end < after.accrue_from
		})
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
	(first_payment, ours): (Option<CivilDate>, &BTreeSet<CivilDate>),
	change: &mut LoanChange,
) -> Result<(Option<CivilDate>, BTreeSet<CivilDate>), CoreError> {
	let Some(span) = current.open else {
		return Ok((None, BTreeSet::new()));
	};
	let first = first_payment.ok_or_else(|| invalid(words::FIRST_PAYMENT))?;
	if first < span.from {
		return Err(invalid(words::FIRST_PAYMENT_EARLY));
	}
	let monthly = wanted.method == LoanMethod::Monthly;
	let mut until = day_before(first)?;
	if first > current.today || monthly && current.stopped().is_some() {
		until = interest_day_until(until, interest_day(current, wanted))?;
	}
	let ends = until >= span.from;
	let next = day_after(until)?;
	let restart = match current.stopped() {
		Some(rate) if !monthly || rate.from > Some(next) => first,
		_ => next,
	};
	let cut_ends = match current.settings.filter(|_| ends) {
		Some(settings) => {
			let picks = |period: &InterestPeriod| current.data.is_added_in(period, span);
			let start = settings.counts_from()?;
			let cuts = Cuts::Stretch {
				from: None,
				until: Some(until),
			};
			change.cut(cut(current.data, settings, start, picks, cuts)?)?
		}
		None => BTreeSet::new(),
	};
	let taken = let_go(current.data, current.account, |period| {
		current.data.is_added_in(period, span)
			&& (!ends || current.data.last_day(period) > until)
			&& !cut_ends.contains(&period.end)
			&& !ours.contains(&period.end)
	})?;
	change.take(taken)?;
	if !ends {
		change.rows.push(remove_span(span));
		return Ok((Some(restart), cut_ends));
	}
	change.rows.push(put_span(InterestSpan {
		until: Some(until),
		asked_paying: true,
		..span.clone()
	}));
	let mut periods = current.data.periods_of(current.account);
	let recorded = periods.any(|period| {
		let stays = cut_ends.contains(&period.end) && has_own_figure(current.data, period);
		period.end == until || stays
	});
	let rate_on = |day| current.data.rate_on(current.account, day);
	let rated_on = if monthly {
		let day = interest_day(current, wanted);
		let spans = current.data.spans_of(current.account);
		month_rated_on(interest_day_from(until, day)?, day, rate_on, spans)?
	} else {
		until
	};
	let builds = rate_on(rated_on).is_some_and(|rate| rate > 0);
	let owed = Some(until) > included(current, wanted);
	change.adds_through = (builds && owed && !recorded).then_some(until);
	Ok((Some(restart), cut_ends))
}

/// Starts a stretch it isn't paid in, or changes the one it is in. Returns that
/// one before and after when its first day moves.
fn payments_stop<'a>(
	current: &Current<'a>,
	since: CivilDate,
	added: ChargedOnAdded,
	change: &mut LoanChange,
) -> Result<Option<(&'a InterestSpan, InterestSpan)>, CoreError> {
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
	let already = current.open.is_some_and(|open| open.from <= from);
	if !already && current.facts.interest_paid_in(from, None).is_some() {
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
	let moved = old.filter(|old| old.from != from);
	change.rows.extend(moved.map(remove_span));
	change.rows.extend(stranded(current.data, current.account));
	change.rows.push(put_span(span.clone()));
	Ok(moved.map(|old| (old, span)))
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
	if old.is_none() || new_dates(before, wanted) {
		after.last_paid = paid_before(current, wanted, spans)?;
		let moved = after.last_paid != wanted.last_payment && !wanted.balance_includes;
		after.set_up_paid = wanted.last_payment.filter(|_| moved);
		after.accrue_from = starts(current, wanted, after.last_paid, day, spans)?;
		after.first_due = match (after.last_paid, wanted.paying) {
			(None, Paying::Yes { .. }) if wanted.last_payment.is_none() => {
				Some(own_first_due(current, wanted, day)?)
			}
			_ => None,
		};
	} else {
		if base.loan_method() != Some(wanted.method) || base.interest_day != day {
			let builds = (wanted.method, day);
			let first_due = first_due_after(&base, &current.facts, builds)?;
			let base = AccountInterest { first_due, ..base };
			after.first_due = first_due;
			if let Some(moved) = rebuilt(&base, &current.facts, builds, spans)? {
				after.accrue_from = moved.accrue_from;
				after.last_paid = moved.last_paid;
				after.set_up_paid = moved.set_up_paid;
			} else {
				after.accrue_from = match base.last_paid {
					Some(paid) => start_after(&current.facts, paid, builds, spans)?,
					None if base.first_due.is_none() && !spans.is_empty() => base.accrue_from,
					None => never_paid_start(&base, &current.facts, builds, spans)?,
				};
			}
		}
	}
	after.periods_from = after.accrue_from;
	after.included_through = included(current, wanted);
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

/// The first due date of a loan never paid, or the day it was lent when only
/// that is known.
fn own_first_due(current: &Current, wanted: &LoanDetails, day: u8) -> Result<CivilDate, CoreError> {
	match wanted.first_due {
		_ if wanted.method != LoanMethod::Monthly => {
			Ok(current.facts.opened().unwrap_or(current.today))
		}
		Some(due) => Ok(due),
		None => interest_day_from(day_after(current.today)?, day),
	}
}

/// The first day of the stretch the last payment is in, or of the one it isn't
/// being paid in now.
fn not_paid_since(wanted: &LoanDetails, spans: &[InterestSpan]) -> Option<CivilDate> {
	if let Paying::No { since, .. } = wanted.paying {
		return Some(since);
	}
	let last = wanted.last_payment?;
	let mut spans = spans.iter();
	let span = spans.find(|span| span.reason == SpanReason::NotPaying && span.covers(last))?;
	Some(span.from)
}

/// The last payment its interest is counted from. One inside a stretch it
/// isn't being paid in covers no interest.
fn paid_before(
	current: &Current,
	wanted: &LoanDetails,
	spans: &[InterestSpan],
) -> Result<Option<CivilDate>, CoreError> {
	let paid = wanted.last_payment;
	let (Some(since), Some(last)) = (not_paid_since(wanted, spans), paid) else {
		return Ok(paid);
	};
	let builds = (wanted.method, interest_day(current, wanted));
	if last < since
		|| included(current, wanted) >= paid
		|| paid != current.facts.last_paid()
		|| !paid_none(&current.facts, last)
		|| covers_first_due(last, since, builds)?
	{
		return Ok(paid);
	}
	Ok(current.facts.paid_by(day_before(since)?))
}

/// INT-11.1: the first day whose interest no payment has covered.
fn starts(
	current: &Current,
	wanted: &LoanDetails,
	last_paid: Option<CivilDate>,
	day: u8,
	spans: &[InterestSpan],
) -> Result<CivilDate, CoreError> {
	let builds = (wanted.method, day);
	if let Some(paid) = last_paid {
		return match not_paid_since(wanted, spans) {
			Some(since) if last_paid != wanted.last_payment => {
				start_after_earlier(&current.facts, paid, builds, spans, since)
			}
			_ => start_after(&current.facts, paid, builds, spans),
		};
	}
	if let Some(since) = not_paid_since(wanted, spans) {
		return Ok(since);
	}
	let due = own_first_due(current, wanted, day)?;
	let lent = current.facts.opened().unwrap_or(due);
	from_first_due(due, lent, wanted.method, day)
}
