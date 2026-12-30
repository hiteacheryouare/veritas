use chrono::{Datelike, Weekday};
use veritas_domain::{
	AccountId, AccountInterest, AccountKind, BudgetData, CategoryId, CategoryKind, CivilDate,
	CoreError, InterestKind, MAX_SAVINGS_RATE_E8, PaidEvery, PeriodStatus, Posting, RateBasis, Row, SavingsCompounding,
	Transaction, day_after, interest_day_until,
};

use super::rates::{pinned, put_new};
use super::{
	RateEntry, hold_waiting, invalid, off, put_period, put_settings, stranded, without_held, words,
};
use crate::accounts::live_account;

/// What the person chooses for a savings account's interest.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SavingsSettings {
	pub active: bool,
	pub posting: Posting,
	pub paid_every: PaidEvery,
	pub compounding: SavingsCompounding,
	/// `None` leaves the day alone, or starts with the last day of the month
	/// and this month.
	pub last_arrived: Option<CivilDate>,
	/// Where it is filed on budget. `None` is [`interest_category`].
	pub category: Option<CategoryId>,
	/// The first rate, or one that replaces it.
	pub rate: Option<(i64, RateBasis)>,
}

/// INT-11.1: a month's last day or last weekday means the last day of every
/// month.
fn interest_day(last_arrived: CivilDate) -> Result<u8, CoreError> {
	let next_weekday = {
		let mut next = day_after(last_arrived)?;
		while matches!(next.naive().weekday(), Weekday::Sat | Weekday::Sun) {
			next = day_after(next)?;
		}
		next
	};
	if next_weekday.year_month() != last_arrived.year_month() {
		return Ok(31);
	}
	Ok(u8::try_from(last_arrived.day()).unwrap_or(31))
}

/// INT-3.2: the income envelope named for interest, or filed as it for tax.
pub fn interest_category(data: &BudgetData) -> Option<CategoryId> {
	let income = || {
		data.categories.values().filter(|category| {
			!category.tombstone
				&& !category.hidden
				&& data.category_kind(&category.id) == CategoryKind::Income
		})
	};
	let taxed = |id: &CategoryId| {
		data.category_meta
			.get(id)
			.and_then(|meta| meta.tax_bucket.as_deref())
			== Some("interest_income")
	};
	income()
		.find(|category| taxed(&category.id))
		.or_else(|| income().find(|category| category.name.trim().eq_ignore_ascii_case("interest")))
		.map(|category| category.id.clone())
}

/// A savings account's settings as its form opens, or what one nobody set up
/// starts with.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SavingsForm {
	/// It has no rate: a tracked account's has its own place.
	pub settings: SavingsSettings,
	/// 1 to 31, and 31 is the last day of any month.
	pub interest_day: u8,
	pub rated: bool,
}

pub fn savings_form(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<SavingsForm, CoreError> {
	let off_budget = live_account(data, account)?.off_budget;
	let stored = data
		.account_interest
		.get(account)
		.filter(|settings| !settings.is_loan());
	let unset = super::finding::unset(data, account, false, today);
	let settings = stored.unwrap_or(&unset);
	let InterestKind::Savings {
		posting,
		paid_every,
		compounding,
		category,
	} = &settings.kind
	else {
		return Err(invalid(words::NOT_SAVINGS));
	};
	let last_arrived = last_arrived(data, settings, today)?;
	Ok(SavingsForm {
		settings: SavingsSettings {
			active: settings.active,
			posting: *posting,
			paid_every: *paid_every,
			compounding: *compounding,
			last_arrived: Some(last_arrived),
			category: filed(data, category.as_ref()).filter(|_| !off_budget),
			rate: None,
		},
		interest_day: settings.interest_day,
		rated: data.rates_of(account).next().is_some(),
	})
}

/// The end of the latest period that was added or skipped.
fn last_answered(data: &BudgetData, account: &AccountId) -> Option<CivilDate> {
	data.periods_of(account)
		.filter(|period| period.status != PeriodStatus::Held)
		.map(|period| period.end)
		.max()
}

/// The date the form opens with.
fn last_arrived(
	data: &BudgetData,
	settings: &AccountInterest,
	today: CivilDate,
) -> Result<CivilDate, CoreError> {
	let yesterday = veritas_domain::day_before(today)?;
	if !settings.active {
		return interest_day_until(yesterday, settings.interest_day);
	}
	let answered = last_answered(data, &settings.account);
	let last = answered.map_or_else(|| veritas_domain::day_before(settings.periods_from), Ok)?;
	Ok(last.min(yesterday))
}

pub(super) fn check_savings(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<(), CoreError> {
	let found = live_account(data, account)?;
	crate::wallet::refuse_card(data, account, words::CARD)?;
	if found.closed {
		return Err(invalid(words::CLOSED));
	}
	if crate::valuations::has_valuations(data, account) {
		return Err(invalid(words::VALUED));
	}
	let balance = crate::loans::balance_on(data, account, today)?;
	let label = data
		.account_meta
		.get(account)
		.and_then(|meta| meta.label.as_deref())
		.and_then(veritas_domain::AccountLabel::from_code);
	if label == Some(veritas_domain::AccountLabel::CreditCard) {
		return Err(invalid(words::CARD));
	}
	let owed = label.is_some_and(|label| label.kind() == AccountKind::Liability)
		|| (found.off_budget && crate::overview::placement(data, account, balance).0);
	if owed {
		return Err(invalid(words::NOT_SAVINGS));
	}
	if super::page::owes_on_credit(data, account, today)? {
		return Err(invalid(words::OWES));
	}
	Ok(())
}

fn category(
	data: &BudgetData,
	account: &AccountId,
	chosen: Option<&CategoryId>,
) -> Result<Option<CategoryId>, CoreError> {
	if live_account(data, account)?.off_budget {
		return Ok(None);
	}
	filed_in(data, chosen).map(Some)
}

fn filed_in(data: &BudgetData, chosen: Option<&CategoryId>) -> Result<CategoryId, CoreError> {
	chosen
		.cloned()
		.or_else(|| interest_category(data))
		.filter(|id| {
			let category = data.categories.get(id);
			category.is_some_and(|category| !category.tombstone)
				&& data.category_kind(id) == CategoryKind::Income
		})
		.ok_or_else(|| invalid(words::INCOME_ENVELOPE))
}

/// Where an account's interest goes on budget. Its own envelope may have been
/// deleted since it was chosen.
pub(super) fn filed(data: &BudgetData, chosen: Option<&CategoryId>) -> Option<CategoryId> {
	let chosen = chosen.and_then(|id| data.resolve_category(id));
	filed_in(data, chosen)
		.ok()
		.or_else(|| interest_category(data))
}

/// The rows that hold an account's interest.
pub(crate) fn booked_rows<'a>(
	data: &'a BudgetData,
	account: &AccountId,
) -> impl Iterator<Item = &'a Transaction> {
	data.periods_of(account)
		.filter_map(|period| data.interest_row(period))
}

/// What moving an account on budget does to its interest (INT-6.12): every
/// row savings earned is filed as income, and a loan's stops being tracked.
pub(crate) fn moved_on_budget(
	data: &BudgetData,
	account: &AccountId,
	chosen: Option<&CategoryId>,
) -> Result<Vec<Row>, CoreError> {
	let Some(settings) = data.account_interest.get(account) else {
		return Ok(Vec::new());
	};
	let mut booked = booked_rows(data, account).peekable();
	let InterestKind::Savings {
		posting,
		paid_every,
		compounding,
		..
	} = settings.kind
	else {
		if booked.peek().is_some() {
			return Err(invalid(words::ADDED_STAYS_OFF));
		}
		return Ok(if settings.active {
			off(data, settings)
		} else {
			Vec::new()
		});
	};
	if !settings.active && booked.peek().is_none() {
		return Ok(Vec::new());
	}
	let category = filed_in(data, chosen)?;
	let mut rows: Vec<Row> = booked
		.map(|row| {
			Row::Transaction(Transaction {
				category: Some(category.clone()),
				..row.clone()
			})
		})
		.collect();
	rows.push(put_settings(AccountInterest {
		kind: InterestKind::Savings {
			posting,
			paid_every,
			compounding,
			category: Some(category),
		},
		..settings.clone()
	}));
	Ok(rows)
}

/// Turns interest on for a savings account, changes how it works, or turns it
/// off.
pub fn save_savings(
	data: &BudgetData,
	account: &AccountId,
	wanted: &SavingsSettings,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let current = data.account_interest.get(account);
	if !wanted.active {
		return Ok(current
			.filter(|settings| settings.active)
			.map(|settings| off(data, settings))
			.unwrap_or_default());
	}
	check_savings(data, account, today)?;
	if wanted.last_arrived.is_some_and(|date| date > today) {
		return Err(invalid(words::DATE_AHEAD));
	}
	let kind = InterestKind::Savings {
		posting: wanted.posting,
		paid_every: wanted.paid_every,
		compounding: wanted.compounding,
		category: category(data, account, wanted.category.as_ref())?,
	};
	let mut rows = Vec::new();
	if let Some((rate_e8, basis)) = wanted.rate {
		let from = data.rates_of(account).next().and_then(|rate| rate.from);
		let entry = RateEntry {
			from,
			rate_e8,
			basis,
			waives_unpaid: false,
		};
		let most = MAX_SAVINGS_RATE_E8;
		rows.extend(put_new(data, account, &entry, None, most, today)?);
	} else if data.rates_of(account).next().is_none() {
		return Err(invalid(words::RATE_FIRST));
	} else if data
		.rates_of(account)
		.any(|rate| rate.rate_e8 > MAX_SAVINGS_RATE_E8)
	{
		return Err(invalid(words::SAVINGS_RATE_RANGE));
	}
	rows.extend(pinned(data, account, AccountKind::Asset));
	match current.filter(|settings| settings.active && !settings.is_loan()) {
		Some(settings) => {
			let mut settings = settings.clone();
			if wanted.rate.is_some() {
				settings.remind_on = None;
				settings.known_balance = None;
				settings.earlier_balance = None;
			}
			rows.extend(changed(data, &settings, kind, wanted.last_arrived, today)?);
		}
		None => rows.extend(started(data, account, kind, wanted.last_arrived, today)?),
	}
	Ok(rows)
}

/// Turns interest on for an account being added, from the 1st of this month.
/// With no income envelope to file it in, what comes waits until one is chosen.
pub fn start_savings(
	data: &BudgetData,
	account: &AccountId,
	rate: &RateEntry,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	check_savings(data, account, today)?;
	let mut rows = put_new(data, account, rate, None, MAX_SAVINGS_RATE_E8, today)?;
	rows.extend(pinned(data, account, AccountKind::Asset));
	let kind = super::finding::unset(data, account, false, today).kind;
	rows.extend(started(data, account, kind, None, today)?);
	Ok(rows)
}

/// "Always Add It": the next ones are booked without asking.
pub fn always_add(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	super::settings_of(data, account)?;
	let settings = SavingsSettings {
		posting: Posting::Auto,
		last_arrived: None,
		..savings_form(data, account, today)?.settings
	};
	save_savings(data, account, &settings, today)
}

/// Nothing before `accrue_from` is ever booked, so turning it on again leaves
/// the gap alone (INT-6.10).
fn started(
	data: &BudgetData,
	account: &AccountId,
	kind: InterestKind,
	last_arrived: Option<CivilDate>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (interest_day, from) = match last_arrived {
		Some(date) => (interest_day(date)?, day_after(date)?),
		None => {
			let day = data
				.account_interest
				.get(account)
				.filter(|settings| !settings.is_loan())
				.map_or(31, |settings| settings.interest_day);
			let before = veritas_domain::day_before(today)?;
			(day, day_after(interest_day_until(before, day)?)?)
		}
	};
	let mut rows: Vec<Row> = without_held(data, account);
	rows.push(put_settings(AccountInterest {
		account: account.clone(),
		active: true,
		kind,
		interest_day,
		accrue_from: from,
		periods_from: from,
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
	}));
	Ok(rows)
}

fn changed(
	data: &BudgetData,
	settings: &AccountInterest,
	kind: InterestKind,
	last_arrived: Option<CivilDate>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let account = &settings.account;
	let parts = |kind: &InterestKind| match kind {
		InterestKind::Savings {
			posting,
			paid_every,
			..
		} => (*posting, *paid_every),
		InterestKind::Loan { .. } => (Posting::Auto, PaidEvery::Month),
	};
	let ((asked, every), (posting, paid_every)) = (parts(&settings.kind), parts(&kind));
	let mut after = AccountInterest {
		kind,
		..settings.clone()
	};
	let answered = last_answered(data, account).is_some();
	let shown = self::last_arrived(data, settings, today)?;
	let last_arrived = last_arrived.filter(|date| {
		*date != shown && day_after(*date).is_ok_and(|from| from != settings.periods_from)
	});
	if let Some(date) = last_arrived {
		after.interest_day = interest_day(date)?;
		if !answered {
			after.accrue_from = day_after(date)?;
			after.periods_from = after.accrue_from;
		}
	}
	let restarted = !answered && last_arrived.is_some();
	let retiled = !restarted && (last_arrived.is_some() || paid_every != every);
	let mut rows = if restarted {
		without_held(data, account)
	} else {
		stranded(data, account)
	};
	if retiled || (!restarted && asked == Posting::Ask && posting == Posting::Auto) {
		let held = hold_waiting(data, account, today)?;
		if retiled {
			let last = held
				.iter()
				.chain(data.periods_of(account))
				.map(|period| period.end)
				.max();
			if let Some(last) = last {
				after.periods_from = day_after(last)?.max(settings.periods_from);
			}
		}
		rows.extend(held.into_iter().map(put_period));
	}
	if data.account_interest.get(account) != Some(&after) {
		rows.push(put_settings(after));
	}
	Ok(rows)
}
