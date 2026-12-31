use chrono::Months;
use veritas_domain::{
	AccountId, AccountInterest, AccountMetaRow, AccountRate, BudgetData, CivilDate, CoreError,
	LoanMethod, MAX_SAVINGS_RATE_E8, RateBasis, Row, SpanReason,
};

use super::{invalid, off, put_rate, put_settings, remove_rate, settings_of, words};

/// One rate as the person typed it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RateEntry {
	/// `None` is from the beginning.
	pub from: Option<CivilDate>,
	pub rate_e8: i64,
	pub basis: RateBasis,
	/// Interest a payment doesn't cover is forgiven (INT-4.11).
	pub waives_unpaid: bool,
}

fn checked(
	data: &BudgetData,
	account: &AccountId,
	entry: &RateEntry,
	most: i64,
) -> Result<AccountRate, CoreError> {
	if !(0..=most).contains(&entry.rate_e8) {
		return Err(invalid(if most > MAX_SAVINGS_RATE_E8 {
			words::LOAN_RATE_RANGE
		} else {
			words::SAVINGS_RATE_RANGE
		}));
	}
	let settings = data.account_interest.get(account);
	let loan = settings.is_some_and(AccountInterest::is_loan);
	let daily = settings
		.and_then(AccountInterest::loan_method)
		.is_some_and(|method| method != LoanMethod::Monthly);
	Ok(AccountRate {
		account: account.clone(),
		from: entry.from,
		rate_e8: entry.rate_e8,
		basis: if loan {
			RateBasis::Nominal
		} else {
			entry.basis
		},
		waives_unpaid: entry.waives_unpaid && daily,
	})
}

/// A rate from a day on. One already on that day is replaced (INT-2.5).
pub fn set_rate(
	data: &BudgetData,
	account: &AccountId,
	entry: &RateEntry,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	crate::accounts::live_account(data, account)?;
	let tracks = data.account_interest.contains_key(account);
	if !tracks && !data.has_loan_details(account) {
		let balance = crate::loans::balance_on(data, account, today)?;
		if !crate::overview::placement(data, account, balance).0 {
			return Err(invalid(words::NOT_TRACKED));
		}
	}
	put_new(data, account, entry, None, data.max_rate_of(account), today)
}

/// [`set_rate`], for a command that turns interest on with it. `gone` is an
/// entry it takes the place of, and `most` the highest rate it can have.
pub(super) fn put_new(
	data: &BudgetData,
	account: &AccountId,
	entry: &RateEntry,
	gone: Option<&AccountRate>,
	most: i64,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let rate = checked(data, account, entry, most)?;
	if data.account_rates.get(&rate.key()) == Some(&rate) {
		return Ok(Vec::new());
	}
	let settings = data.account_interest.get(account);
	let settings = settings.filter(|settings| settings.is_loan());
	let after = settings.map(|settings| AccountInterest {
		rate_confirmed_on: Some(today),
		rate_check_months: match settings.rate_check_months {
			None | Some(12) if stops(data, &rate, gone) => Some(6),
			months => months,
		},
		..settings.clone()
	});
	let changed = after.filter(|after| Some(after) != settings);
	Ok(std::iter::once(put_rate(rate))
		.chain(changed.map(put_settings))
		.collect())
}

/// Whether nobody is paying the loan and this 0% has no end, so its interest
/// could start again unnoticed (INT-4.10).
fn stops(data: &BudgetData, rate: &AccountRate, gone: Option<&AccountRate>) -> bool {
	let unpaid = data
		.spans_of(&rate.account)
		.any(|span| span.reason == SpanReason::NotPaying && span.until.is_none());
	let ends = data
		.rates_of(&rate.account)
		.any(|other| Some(other) != gone && other.from > rate.from && other.rate_e8 > 0);
	rate.rate_e8 == 0 && unpaid && !ends
}

/// Edit Rate: the entry from `from` becomes `entry`, on another day or not.
pub fn replace_rate(
	data: &BudgetData,
	account: &AccountId,
	from: Option<CivilDate>,
	entry: &RateEntry,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let old = data
		.account_rates
		.get(&(account.clone(), from))
		.ok_or_else(|| invalid(words::NO_SUCH_RATE))?;
	crate::accounts::live_account(data, account)?;
	let gone = (entry.from != from).then_some(old);
	let mut rows: Vec<Row> = gone.map(remove_rate).into_iter().collect();
	let most = data.max_rate_of(account);
	rows.extend(put_new(data, account, entry, gone, most, today)?);
	Ok(rows)
}

/// The rate before it covers its days. Without the only one, interest turns
/// off (INT-2.7).
pub fn delete_rate(
	data: &BudgetData,
	account: &AccountId,
	from: Option<CivilDate>,
) -> Result<Vec<Row>, CoreError> {
	let rate = data
		.account_rates
		.get(&(account.clone(), from))
		.ok_or_else(|| invalid(words::NO_SUCH_RATE))?;
	let mut rows = vec![remove_rate(rate)];
	if data.rates_of(account).count() == 1
		&& let Some(settings) = data.tracked_interest(account)
	{
		rows.extend(off(data, settings));
	}
	Ok(rows)
}

fn confirmed(data: &BudgetData, account: &AccountId, today: CivilDate) -> Option<Row> {
	let settings = data.account_interest.get(account)?;
	(settings.is_loan() && settings.rate_confirmed_on != Some(today)).then(|| {
		put_settings(AccountInterest {
			rate_confirmed_on: Some(today),
			..settings.clone()
		})
	})
}

/// "Still 7.25%" (INT-2.9).
pub fn confirm_rate(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	settings_of(data, account)?;
	Ok(confirmed(data, account, today).into_iter().collect())
}

/// An answer about a loan's rate on Update all values (INT-2.9).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RateAnswer {
	Still,
	/// From today.
	New(i64),
	NeverAsk,
}

pub fn answer_rate(
	data: &BudgetData,
	account: &AccountId,
	answer: RateAnswer,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let settings = settings_of(data, account)?;
	match answer {
		RateAnswer::Still => confirm_rate(data, account, today),
		RateAnswer::New(rate_e8) => {
			let now = data.rate_entry_on(account, today);
			if now.is_some_and(|now| now.rate_e8 == rate_e8) {
				return confirm_rate(data, account, today);
			}
			let entry = RateEntry {
				from: Some(today),
				rate_e8,
				basis: RateBasis::Nominal,
				waives_unpaid: now.is_some_and(|now| now.waives_unpaid),
			};
			set_rate(data, account, &entry, today)
		}
		RateAnswer::NeverAsk => Ok(vec![put_settings(AccountInterest {
			rate_check_months: None,
			..settings.clone()
		})]),
	}
}

/// Whether it is time to ask if a loan's rate is still right. A loan nobody
/// has checked counts from the day its interest did.
pub fn check_due(settings: &AccountInterest, today: CivilDate) -> bool {
	let last = settings.rate_confirmed_on.unwrap_or(settings.accrue_from);
	settings.rate_check_months.is_some_and(|months| {
		last.naive()
			.checked_add_months(Months::new(u32::from(months)))
			.is_some_and(|due| due <= today.naive())
	})
}

/// Pins what the account is, so its balance can't turn it into something else
/// (INT-1).
pub(super) fn pinned(
	data: &BudgetData,
	account: &AccountId,
	kind: veritas_domain::AccountKind,
) -> Option<Row> {
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	let off_budget = data
		.accounts
		.get(account)
		.is_some_and(|account| account.off_budget);
	(off_budget && meta.kind.is_none()).then(|| {
		Row::AccountMeta(AccountMetaRow {
			account: account.clone(),
			meta: veritas_domain::AccountMeta {
				kind: Some(kind),
				..meta
			},
		})
	})
}
