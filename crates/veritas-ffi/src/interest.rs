//! v87. Interest on savings accounts and loans (docs/finance/interest.md):
//! what an account, its rates and Accounts show, and everything a person can
//! do about it. Dates are `YYYY-MM-DD`, and an amount of interest is a
//! magnitude unless it says otherwise.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountRate, BudgetData, CategoryId, CivilDate, CoreError, Money, Row,
	TransactionId, UnpaidFigureId,
};
use veritas_rules::Entry;
use veritas_session::UndoName;
use veritas_session::interest as core;

use crate::accounts::TransactionDraft;
use crate::budget::{civil_date, money};
use crate::commands::now_ms;
use crate::records::NumberStyle;
use crate::session::Session;
use crate::{FfiError, guard};

macro_rules! mirrored {
	($(#[$doc:meta])* $name:ident = $core:path { $($(#[$note:meta])* $variant:ident = $of:ident),+ $(,)? }) => {
		$(#[$doc])*
		#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
		pub enum $name {
			$($(#[$note])* $variant,)+
		}

		impl From<$core> for $name {
			fn from(value: $core) -> Self {
				use $core as Core;
				match value {
					$(Core::$of => $name::$variant,)+
				}
			}
		}

		impl From<$name> for $core {
			fn from(value: $name) -> Self {
				use $core as Core;
				match value {
					$($name::$variant => Core::$of,)+
				}
			}
		}
	};
}

mirrored! {
	/// Whether a rate is the interest rate itself or an APY. A loan's is
	/// always `InterestRate`.
	InterestBasis = veritas_domain::RateBasis {
		InterestRate = Nominal,
		Apy = Apy,
	}
}

mirrored! {
	InterestPosting = veritas_domain::Posting {
		AskMe = Ask,
		AddIt = Auto,
	}
}

mirrored! {
	InterestArrives = veritas_domain::PaidEvery {
		EveryMonth = Month,
		EveryThreeMonths = Quarter,
	}
}

mirrored! {
	InterestCompounds = veritas_domain::SavingsCompounding {
		EveryDay = Daily,
		WhenPaid = WhenPaid,
	}
}

mirrored! {
	LoanInterestMethod = veritas_domain::LoanMethod {
		Monthly = Monthly,
		Daily = Daily365,
		/// How student loans count a year.
		DailyOverAYearOf36525 = Daily36525,
	}
}

mirrored! {
	LoanStretchReason = veritas_domain::SpanReason {
		NotPaying = NotPaying,
		/// Each payment is recorded whole, so its interest is added instead.
		WholePayments = WholeTransfers,
	}
}

/// Whether an account can have interest, and as what.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum InterestHome {
	/// Closed, a card, or an account with values. Offer nothing.
	None,
	/// `usual` for an account kept as savings, where Add a Rate takes the
	/// figure's place. On any other it is only in the menu.
	Savings {
		usual: bool,
	},
	Loan,
	/// It has to move off budget first.
	BudgetLoan,
}

impl From<core::InterestHome> for InterestHome {
	fn from(home: core::InterestHome) -> Self {
		match home {
			core::InterestHome::None => InterestHome::None,
			core::InterestHome::Savings { usual } => InterestHome::Savings { usual },
			core::InterestHome::Loan => InterestHome::Loan,
			core::InterestHome::BudgetLoan => InterestHome::BudgetLoan,
		}
	}
}

/// One rate of an account. `rateE8` is a year's rate times 100,000,000, so
/// 4400000 is 4.40%.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRate {
	/// The first day it covers. `nil` is from the beginning, and there is at
	/// most one of those.
	pub from: Option<String>,
	/// The last day it covers. `nil` when no later rate follows it.
	pub until: Option<String>,
	pub rate_e8: i64,
	pub basis: InterestBasis,
	/// Interest a payment doesn't cover is forgiven.
	pub forgives_unpaid: bool,
}

fn rate(rate: &AccountRate, until: Option<CivilDate>) -> InterestRate {
	InterestRate {
		from: day(rate.from),
		until: day(until),
		rate_e8: rate.rate_e8,
		basis: rate.basis.into(),
		forgives_unpaid: rate.waives_unpaid,
	}
}

/// A rate as it is typed. `from` is the day it starts, and `nil` is from the
/// beginning.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRateDraft {
	pub from: Option<String>,
	pub rate_e8: i64,
	pub basis: InterestBasis,
	#[uniffi(default = false)]
	pub forgives_unpaid: bool,
}

impl InterestRateDraft {
	pub(crate) fn core(&self) -> Result<core::RateEntry, CoreError> {
		Ok(core::RateEntry {
			from: date(self.from.as_deref())?,
			rate_e8: self.rate_e8,
			basis: self.basis.into(),
			waives_unpaid: self.forgives_unpaid,
		})
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestDays {
	pub start: String,
	pub end: String,
}

/// Some days of an entry and the rate they had.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRateDays {
	pub rate_e8: i64,
	pub basis: InterestBasis,
	pub start: String,
	pub end: String,
}

/// A transaction that may already be an entry's interest.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestCandidate {
	pub transaction_id: String,
	pub payee: Option<String>,
	pub amount: i64,
	pub date: String,
}

/// Interest that waits for the person. `end` names it in every command, and
/// is the day it is added on.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestEntry {
	pub account_id: String,
	pub start: String,
	pub end: String,
	pub is_loan: bool,
	/// About how much it is.
	pub amount: i64,
	/// The rates its days had, oldest first.
	pub rates: Vec<InterestRateDays>,
	/// Its first days, when the account had no rate yet.
	pub no_rate: Option<InterestDays>,
	/// Ask whether this is the interest, with "No, Add" and "Yes, That's It".
	pub candidate: Option<InterestCandidate>,
	/// The day the account was reconciled, when that is past `end`.
	pub reconciled_past: Option<String>,
	/// v89. Later payments on the loan have more interest than built since this,
	/// so some of it may be paid.
	#[uniffi(default = None)]
	pub may_be_paid: Option<InterestMayBePaid>,
	/// v89. Set on unpaid interest the person typed, and names it in every
	/// command that takes `end`. `start` and `end` are its date.
	#[uniffi(default = None)]
	pub unpaid_id: Option<String>,
}

/// v89. How much of a waiting entry payments may have paid, and what is left
/// of it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct InterestMayBePaid {
	pub paid: i64,
	pub left: i64,
}

fn entry(data: &BudgetData, entry: Entry) -> Result<InterestEntry, CoreError> {
	let candidate = entry
		.maybe
		.as_ref()
		.and_then(|id| data.transactions.get(id))
		.map(|row| {
			let payee = row.payee.as_ref();
			let payee = payee.map(|id| data.resolve_payee(id).unwrap_or(id));
			Ok::<_, CoreError>(InterestCandidate {
				transaction_id: row.id.to_string(),
				payee: payee
					.and_then(|id| data.payees.get(id))
					.map(|payee| payee.name.clone())
					.or_else(|| row.imported_payee.clone()),
				amount: magnitude(row.amount)?,
				date: row.date.to_string(),
			})
		})
		.transpose()?;
	let amount = magnitude(entry.amount)?;
	let may_be_paid = entry.may_be_paid.map(|paid| InterestMayBePaid {
		paid: paid.minor(),
		left: amount - paid.minor(),
	});
	Ok(InterestEntry {
		may_be_paid,
		unpaid_id: entry.unpaid.map(|id| id.to_string()),
		account_id: entry.account.to_string(),
		start: entry.start.to_string(),
		end: entry.end.to_string(),
		is_loan: entry.loan,
		amount,
		rates: entry
			.rates
			.iter()
			.map(|days| InterestRateDays {
				rate_e8: days.rate.rate_e8,
				basis: days.rate.basis.into(),
				start: days.start.to_string(),
				end: days.end.to_string(),
			})
			.collect(),
		no_rate: entry.unrated.map(|(start, end)| InterestDays {
			start: start.to_string(),
			end: end.to_string(),
		}),
		candidate,
		reconciled_past: day(entry.reconciled),
	})
}

fn entries(data: &BudgetData, waiting: Vec<Entry>) -> Result<Vec<InterestEntry>, CoreError> {
	waiting.into_iter().map(|one| entry(data, one)).collect()
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRateUsed {
	pub rate_e8: i64,
	pub basis: InterestBasis,
}

/// The waiting entries a shortened list leaves out (INT-6.14).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestHidden {
	/// The `end` of each, oldest first.
	pub ends: Vec<String>,
	pub count: u32,
	/// About how much they come to together.
	pub total: i64,
	/// Every rate they used, oldest first, when the entries shown don't name
	/// them all. Empty otherwise.
	pub rates: Vec<InterestRateUsed>,
}

/// The changed estimates a shortened list leaves out.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestHiddenRevisions {
	/// The `end` of each, oldest first.
	pub ends: Vec<String>,
	pub count: u32,
	/// What was recorded for them together, and what they come to now.
	pub recorded: i64,
	pub now: i64,
}

fn hidden(waiting: &[Entry]) -> Result<Option<InterestHidden>, CoreError> {
	let Some(rest) = core::hidden_entries(waiting)? else {
		return Ok(None);
	};
	let rates = rest.rates.iter().map(|(rate_e8, basis)| InterestRateUsed {
		rate_e8: *rate_e8,
		basis: (*basis).into(),
	});
	Ok(Some(InterestHidden {
		count: count(rest.ends.len()),
		ends: rest.ends.iter().map(ToString::to_string).collect(),
		total: magnitude(rest.total)?,
		rates: rates.collect(),
	}))
}

/// A recorded estimate that a later change made different.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRevision {
	pub end: String,
	pub recorded: i64,
	pub now: i64,
	/// v89. As `InterestEntry.unpaid_id`. `end` is its date.
	#[uniffi(default = None)]
	pub unpaid_id: Option<String>,
}

/// How the last estimate compares with the bank's own figure.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestComparison {
	pub end: String,
	/// How far below the bank's figure ours was. Negative is above it, and 0
	/// matched it.
	pub below_banks: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestBalance {
	/// A loan's is what it owes, above 0.
	pub balance: i64,
	pub on: String,
}

impl InterestBalance {
	fn core(&self) -> Result<core::Look, CoreError> {
		Ok(core::Look {
			balance: money(self.balance),
			on: civil_date(&self.on)?,
		})
	}
}

impl From<core::Look> for InterestBalance {
	fn from(look: core::Look) -> Self {
		InterestBalance {
			balance: look.balance.minor(),
			on: look.on.to_string(),
		}
	}
}

/// The rate of an account is being worked out from its balances.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestFinding {
	pub last: InterestBalance,
	pub ask_on: String,
	/// It is time to ask.
	pub is_due: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LoanChargedOnAdded {
	NotYet,
	From { date: String },
	AsAdded,
}

impl From<core::ChargedOnAdded> for LoanChargedOnAdded {
	fn from(charged: core::ChargedOnAdded) -> Self {
		match charged {
			core::ChargedOnAdded::NotYet => LoanChargedOnAdded::NotYet,
			core::ChargedOnAdded::From(date) => LoanChargedOnAdded::From {
				date: date.to_string(),
			},
			core::ChargedOnAdded::AsAdded => LoanChargedOnAdded::AsAdded,
		}
	}
}

impl LoanChargedOnAdded {
	fn core(&self) -> Result<core::ChargedOnAdded, CoreError> {
		Ok(match self {
			LoanChargedOnAdded::NotYet => core::ChargedOnAdded::NotYet,
			LoanChargedOnAdded::From { date } => core::ChargedOnAdded::From(civil_date(date)?),
			LoanChargedOnAdded::AsAdded => core::ChargedOnAdded::AsAdded,
		})
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanNotPaying {
	pub since: String,
	/// The interest added since.
	pub added: i64,
	pub charged_on_added: LoanChargedOnAdded,
}

/// What to ask about a loan, once each.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LoanQuestion {
	/// `nil` when it never had a payment.
	StillPaying { last_paid: Option<String> },
	/// A payment came while it isn't being paid.
	PayingAgain { date: String, amount: i64 },
}

fn loan_question(question: veritas_rules::LoanQuestion) -> LoanQuestion {
	match question {
		veritas_rules::LoanQuestion::StillPaying { last_paid } => LoanQuestion::StillPaying {
			last_paid: day(last_paid),
		},
		veritas_rules::LoanQuestion::PayingAgain { date, amount, .. } => {
			LoanQuestion::PayingAgain {
				date: date.to_string(),
				amount: amount.minor(),
			}
		}
	}
}

/// A payment recorded as one transfer, with the interest that was due in it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanWholePayment {
	pub transaction_id: String,
	pub date: String,
	pub amount: i64,
	pub interest: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanInterest {
	/// Balance owed.
	pub owed: i64,
	/// The balance today when it is above 0.
	pub overpaid: Option<i64>,
	/// Including interest, an estimate. `nil` when it equals `owed` or the loan
	/// is overpaid.
	pub with_interest: Option<i64>,
	/// Set while its interest is added to the balance.
	pub not_paying: Option<LoanNotPaying>,
	pub question: Option<LoanQuestion>,
	pub whole_payment: Option<LoanWholePayment>,
}

fn loan_interest(loan: core::LoanToday) -> Result<LoanInterest, CoreError> {
	let owes = loan.overpaid.is_none();
	let unpaid = Some(loan.unpaid).filter(|unpaid| owes && *unpaid > Money::ZERO);
	Ok(LoanInterest {
		owed: loan.owed.minor(),
		overpaid: loan.overpaid.map(Money::minor),
		with_interest: unpaid
			.map(|unpaid| loan.owed.checked_add(unpaid))
			.transpose()?
			.map(Money::minor),
		not_paying: loan.not_paying.map(|not| LoanNotPaying {
			since: not.since.to_string(),
			added: not.added.minor(),
			charged_on_added: not.charged_on_added.into(),
		}),
		question: loan.question.map(loan_question),
		whole_payment: loan.whole_payment.map(|whole| LoanWholePayment {
			transaction_id: whole.transaction.to_string(),
			date: whole.on.to_string(),
			amount: whole.amount.minor(),
			interest: whole.interest.minor(),
		}),
	})
}

/// What a savings account's form holds.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SavingsInterest {
	/// Keep track of interest.
	pub is_on: bool,
	pub posting: InterestPosting,
	pub arrives: InterestArrives,
	pub compounds: InterestCompounds,
	/// `nil` leaves the interest day as it is. Send it only when the person
	/// changed it.
	pub last_arrived: Option<String>,
	/// Where it goes on budget. `nil` is the envelope for interest.
	pub category_id: Option<String>,
	/// The first rate, or one that replaces the first. `from` is not read.
	#[uniffi(default = None)]
	pub rate: Option<InterestRateDraft>,
}

impl SavingsInterest {
	fn core(&self) -> Result<core::SavingsSettings, CoreError> {
		Ok(core::SavingsSettings {
			active: self.is_on,
			posting: self.posting.into(),
			paid_every: self.arrives.into(),
			compounding: self.compounds.into(),
			last_arrived: date(self.last_arrived.as_deref())?,
			category: self.category_id.as_deref().map(CategoryId::new),
			rate: self
				.rate
				.as_ref()
				.map(|rate| (rate.rate_e8, rate.basis.into())),
		})
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SavingsInterestForm {
	pub interest: SavingsInterest,
	/// 1 to 31, and 31 is the last day of every month.
	pub interest_day: u8,
	/// It has a rate, which has its own place, so the form needn't ask.
	pub has_rate: bool,
}

/// Everything an account's page shows about interest.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountInterest {
	pub home: InterestHome,
	/// Its interest is being kept track of. A `rate` without it reads
	/// "Interest is off".
	pub is_on: bool,
	/// Today's.
	pub rate: Option<InterestRate>,
	/// The first one that starts after today.
	pub next_rate: Option<InterestRate>,
	pub finding: Option<InterestFinding>,
	/// Oldest first. Only the first can be answered.
	pub waiting: Vec<InterestEntry>,
	/// v88. What Add All adds: the first `entries` of `waiting`.
	pub can_add: InterestAdded,
	pub revised: Vec<InterestRevision>,
	/// What to leave out of `waiting` until the person asks for all of it.
	#[uniffi(default = None)]
	pub hidden: Option<InterestHidden>,
	/// The same for `revised`.
	#[uniffi(default = None)]
	pub hidden_revised: Option<InterestHiddenRevisions>,
	pub comparison: Option<InterestComparison>,
	/// `nil` on a loan.
	pub savings: Option<SavingsInterestForm>,
	/// `nil` on everything else.
	pub loan: Option<LoanInterest>,
}

fn account_interest(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<AccountInterest, CoreError> {
	let now = core::account_today(data, account, today)?;
	let savings = matches!(now.home, core::InterestHome::Savings { .. })
		.then(|| core::savings_form(data, account, today))
		.transpose()?;
	let adds = now.waiting.iter().take(core::can_add(&now.waiting));
	Ok(AccountInterest {
		home: now.home.into(),
		is_on: now.tracked,
		rate: now.rate.as_ref().map(|now| rate(now, None)),
		next_rate: now.next_rate.as_ref().map(|next| rate(next, None)),
		finding: now.finding.map(|(last, ask_on)| InterestFinding {
			last: last.into(),
			ask_on: ask_on.to_string(),
			is_due: ask_on <= today,
		}),
		can_add: interest_added(&of_entries(adds)),
		hidden: hidden(&now.waiting)?,
		hidden_revised: core::hidden_revisions(&now.revised)?
			.map(|rest| {
				Ok::<_, CoreError>(InterestHiddenRevisions {
					count: count(rest.ends.len()),
					ends: rest.ends.iter().map(ToString::to_string).collect(),
					recorded: magnitude(rest.recorded)?,
					now: magnitude(rest.now)?,
				})
			})
			.transpose()?,
		waiting: entries(data, now.waiting)?,
		revised: now
			.revised
			.iter()
			.map(|revised| {
				Ok::<_, CoreError>(InterestRevision {
					end: revised.end.to_string(),
					recorded: magnitude(revised.recorded)?,
					now: magnitude(revised.now)?,
					unpaid_id: revised.unpaid().map(ToString::to_string),
				})
			})
			.collect::<Result<_, _>>()?,
		comparison: now
			.how_close
			.map(|close| {
				Ok::<_, CoreError>(InterestComparison {
					end: close.end.to_string(),
					below_banks: close.banks.checked_sub(close.ours)?.minor(),
				})
			})
			.transpose()?,
		savings: savings.map(savings_form),
		loan: now.loan.map(loan_interest).transpose()?,
	})
}

fn savings_form(form: core::SavingsForm) -> SavingsInterestForm {
	let settings = form.settings;
	SavingsInterestForm {
		interest: SavingsInterest {
			is_on: settings.active,
			posting: settings.posting.into(),
			arrives: settings.paid_every.into(),
			compounds: settings.compounding.into(),
			last_arrived: day(settings.last_arrived),
			category_id: settings.category.map(|id| id.to_string()),
			rate: None,
		},
		interest_day: form.interest_day,
		has_rate: form.rated,
	}
}

/// Days a loan's interest was added to its balance.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanStretch {
	/// The first day names it in every command.
	pub from: String,
	/// `nil` while it goes on.
	pub until: Option<String>,
	/// When the interest added before it starts being charged interest.
	pub charged_from: Option<String>,
	pub reason: LoanStretchReason,
	/// The interest added in it.
	#[uniffi(default = 0)]
	pub added: i64,
}

impl LoanStretch {
	fn core(&self) -> Result<core::SpanEntry, CoreError> {
		Ok(core::SpanEntry {
			from: civil_date(&self.from)?,
			until: date(self.until.as_deref())?,
			capitalizes_on: date(self.charged_from.as_deref())?,
			reason: self.reason.into(),
		})
	}
}

/// All Rates.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestRates {
	/// Newest first.
	pub rates: Vec<InterestRate>,
	/// When a loan's rate was last checked.
	pub last_checked: Option<String>,
	/// Deleting the only rate turns interest off, so its toast says so.
	pub deleting_turns_off: bool,
	/// A loan's, newest first.
	pub stretches: Vec<LoanStretch>,
}

fn interest_rates(data: &BudgetData, account: &AccountId) -> Result<InterestRates, CoreError> {
	let settings = data.account_interest.get(account);
	let mut rates = core::rate_days(data, account)?;
	rates.reverse();
	let mut stretches = core::span_days(data, account)?;
	stretches.reverse();
	Ok(InterestRates {
		deleting_turns_off: rates.len() == 1 && data.tracked_interest(account).is_some(),
		rates: rates.iter().map(|one| rate(&one.rate, one.until)).collect(),
		last_checked: day(settings
			.filter(|settings| settings.is_loan())
			.and_then(|settings| settings.rate_confirmed_on)),
		stretches: stretches
			.iter()
			.map(|one| LoanStretch {
				from: one.span.from.to_string(),
				until: day(one.span.until),
				charged_from: day(one.span.capitalizes_on),
				reason: one.span.reason.into(),
				added: one.added.minor(),
			})
			.collect(),
	})
}

/// How many entries were added, or would be, for the toast.
#[derive(Debug, Clone, PartialEq, Eq, Default, uniffi::Record)]
pub struct InterestAdded {
	pub entries: u32,
	/// Different months among the periods' entries.
	pub months: u32,
	/// The last day of the one entry's month, when it is one month.
	pub month: Option<String>,
	/// The dates of the entries for unpaid interest the person typed, oldest
	/// first. They are in no month.
	#[uniffi(default = [])]
	pub unpaid_on: Vec<String>,
}

pub(crate) fn interest_added(added: &core::Added) -> InterestAdded {
	let ends = &added.ends;
	let mut months: Vec<_> = ends.iter().map(|end| end.year_month()).collect();
	months.sort_unstable();
	months.dedup();
	let mut unpaid = added.unpaid.clone();
	unpaid.sort_unstable();
	InterestAdded {
		entries: count(added.entries()),
		months: count(months.len()),
		month: day(ends.first().copied().filter(|_| months.len() == 1)),
		unpaid_on: unpaid.iter().map(ToString::to_string).collect(),
	}
}

fn of_entries<'a>(entries: impl Iterator<Item = &'a Entry>) -> core::Added {
	let mut added = core::Added::default();
	for entry in entries {
		added.push(entry.end, entry.unpaid.is_some());
	}
	added
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanRateCheck {
	/// `nil` when nobody checked it yet.
	pub last_checked: Option<String>,
	pub rate_e8: Option<i64>,
}

/// One account with something to answer.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountInterestWaiting {
	pub account_id: String,
	/// Oldest first.
	pub waiting: Vec<InterestEntry>,
	/// What to leave out of `waiting` until the person asks for all of it.
	#[uniffi(default = None)]
	pub hidden: Option<InterestHidden>,
	pub question: Option<LoanQuestion>,
	/// The last balance given, once it is time to ask for the next.
	pub balance_due: Option<InterestBalance>,
	/// Set once its rate is due for a check.
	pub rate_check: Option<LoanRateCheck>,
}

/// Interest on every account, for Accounts, the sidebar and Update all
/// values.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestOverview {
	/// Only accounts with something to answer or a rate to check.
	pub accounts: Vec<AccountInterestWaiting>,
	/// Every waiting entry, for the sidebar.
	pub waiting: u32,
	/// What Add All Interest would add.
	pub can_add: InterestAdded,
	/// v88. Every open account with a rate whose `home` is `savings`, its
	/// interest on or off.
	#[uniffi(default = [])]
	pub savings: Vec<SavingsPosting>,
}

/// v88. How one account's interest is added.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SavingsPosting {
	pub account_id: String,
	pub posting: InterestPosting,
}

/// How interest being typed is counted already (INT-4.1b).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum InterestCountedElsewhere {
	/// An interest transaction in the account of a loan that's being paid. Its
	/// interest comes from its payments.
	InPayments,
	/// v89. More of a payment's `interest` on a loan than it had left to pay,
	/// with how much was counted when we added it.
	Added {
		interest: i64,
		twice: crate::money::LoanInterestTwice,
	},
}

impl From<core::CountedElsewhere> for InterestCountedElsewhere {
	fn from(found: core::CountedElsewhere) -> Self {
		match found {
			core::CountedElsewhere::InPayments => Self::InPayments,
			core::CountedElsewhere::Added { interest, twice } => Self::Added {
				interest: interest.minor(),
				twice: twice.into(),
			},
		}
	}
}

fn overview(data: &BudgetData, today: CivilDate) -> Result<InterestOverview, CoreError> {
	let mut waiting = 0;
	let mut can_add = core::Added::default();
	let mut accounts = Vec::new();
	for row in core::overview(data, today)? {
		waiting += row.waiting.len();
		let adds = row.waiting.iter().take(core::can_add(&row.waiting));
		can_add.extend(of_entries(adds));
		accounts.push(AccountInterestWaiting {
			rate_check: row.check_rate.map(|last_checked| LoanRateCheck {
				last_checked: day(last_checked),
				rate_e8: data.rate_on(&row.account, today),
			}),
			account_id: row.account.to_string(),
			hidden: hidden(&row.waiting)?,
			waiting: entries(data, row.waiting)?,
			question: row.question.map(loan_question),
			balance_due: row.finding.map(Into::into),
		});
	}
	Ok(InterestOverview {
		accounts,
		waiting: count(waiting),
		can_add: interest_added(&can_add),
		savings: core::savings_postings(data, today)?
			.into_iter()
			.map(|(account, posting)| SavingsPosting {
				account_id: account.to_string(),
				posting: posting.into(),
			})
			.collect(),
	})
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LoanPaying {
	/// `first_payment` is needed when it wasn't being paid until now.
	Yes { first_payment: Option<String> },
	No {
		since: String,
		/// Is interest still building?
		is_building: bool,
		/// When it starts again, with `isBuilding` false. `nil` is not sure
		/// yet.
		starts_again: Option<String>,
		charged_on_added: LoanChargedOnAdded,
	},
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Enum)]
pub enum LoanBillSwitch {
	#[default]
	Leave,
	Pause,
	Resume,
}

/// Loan details.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanDetails {
	/// The rate it has while its interest builds.
	pub rate_e8: Option<i64>,
	pub paying: LoanPaying,
	pub payment: Option<i64>,
	pub payment_day: Option<u8>,
	pub lender: Option<String>,
	pub method: LoanInterestMethod,
	/// 1, 3, 6 or 12. `nil` never asks.
	pub check_months: Option<u8>,
	pub last_payment: Option<String>,
	/// When a monthly loan nothing was paid to yet has its first payment due.
	pub first_due: Option<String>,
	/// All the interest unpaid just after the last payment, or on the day its
	/// interest counts from when it was never paid. What is in the balance
	/// already is part of it.
	pub unpaid: Option<i64>,
	/// The balance the loan was added with already has its unpaid interest, so
	/// none is added for that day or before it.
	#[uniffi(default = false)]
	pub balance_includes_interest: bool,
	pub bill: LoanBillSwitch,
}

impl From<core::LoanDetails> for LoanDetails {
	fn from(details: core::LoanDetails) -> Self {
		LoanDetails {
			rate_e8: details.rate_e8,
			paying: match details.paying {
				core::Paying::Yes { first_payment } => LoanPaying::Yes {
					first_payment: day(first_payment),
				},
				core::Paying::No {
					since,
					interest,
					added,
				} => {
					let (is_building, starts_again) = match interest {
						core::StillBuilding::Yes => (true, None),
						core::StillBuilding::No { again } => (false, again),
					};
					LoanPaying::No {
						since: since.to_string(),
						is_building,
						starts_again: day(starts_again),
						charged_on_added: added.into(),
					}
				}
			},
			payment: details.payment.map(Money::minor),
			payment_day: details.payment_day,
			lender: details.lender,
			method: details.method.into(),
			check_months: details.check_months,
			last_payment: day(details.last_payment),
			first_due: day(details.first_due),
			unpaid: details.unpaid.map(Money::minor),
			balance_includes_interest: details.balance_includes,
			bill: LoanBillSwitch::Leave,
		}
	}
}

impl LoanDetails {
	fn core(&self) -> Result<core::LoanDetails, CoreError> {
		Ok(core::LoanDetails {
			rate_e8: self.rate_e8,
			paying: match &self.paying {
				LoanPaying::Yes { first_payment } => core::Paying::Yes {
					first_payment: date(first_payment.as_deref())?,
				},
				LoanPaying::No {
					since,
					is_building,
					starts_again,
					charged_on_added,
				} => core::Paying::No {
					since: civil_date(since)?,
					interest: if *is_building {
						core::StillBuilding::Yes
					} else {
						core::StillBuilding::No {
							again: date(starts_again.as_deref())?,
						}
					},
					added: charged_on_added.core()?,
				},
			},
			payment: self.payment.map(money),
			payment_day: self.payment_day,
			lender: self.lender.clone(),
			method: self.method.into(),
			check_months: self.check_months,
			last_payment: date(self.last_payment.as_deref())?,
			first_due: date(self.first_due.as_deref())?,
			unpaid: self.unpaid.map(money),
			balance_includes: self.balance_includes_interest,
			bill: match self.bill {
				LoanBillSwitch::Leave => core::BillSwitch::Leave,
				LoanBillSwitch::Pause => core::BillSwitch::Pause,
				LoanBillSwitch::Resume => core::BillSwitch::Resume,
			},
		})
	}
}

/// The bill that pays a loan.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanDetailsBill {
	pub bill_id: String,
	pub is_paused: bool,
	pub amount: Option<i64>,
	/// Its next date.
	pub date: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanDetailsForm {
	pub details: LoanDetails,
	pub is_on: bool,
	/// `details.lastPayment` is in the register, so the form needn't ask.
	pub has_payment: bool,
	/// `nil` shows no switch.
	pub bill: Option<LoanDetailsBill>,
	/// What Not right now starts with.
	pub since: String,
	/// v89.
	pub in_balance: LoanUnpaidInBalance,
}

/// v89. What the balance says about `LoanDetails.unpaid`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanUnpaidInBalance {
	/// What the entries in the register still hold of it, 0 when they hold none.
	/// It doesn't follow a figure the person is typing.
	pub interest: i64,
	/// How much more the loan holds than a figure the person is typing. Saving
	/// won't lower it. `nil` when it isn't, and while `LoanDetails.unpaid` is
	/// what the form opened with.
	pub more: Option<i64>,
	/// The day `LoanDetails.unpaid` is about on a loan never paid, instead of
	/// its last payment.
	pub never_paid: Option<String>,
	/// The day `LoanDetails.unpaid` is about: the latest payment's date, or
	/// `never_paid`.
	#[uniffi(default = None)]
	pub about: Option<String>,
	/// How much more the person's figure is than the loan holds, because its
	/// entry has another amount that we don't change. `nil` as `more` is.
	#[uniffi(default = None)]
	pub short: Option<LoanUnpaidShort>,
}

/// v89. What a figure the person typed has that the loan's interest hasn't.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanUnpaidShort {
	pub amount: i64,
	/// The date of the unpaid interest entry to change in the register.
	pub entry_date: String,
}

impl From<core::InBalance> for LoanUnpaidInBalance {
	fn from(has: core::InBalance) -> Self {
		LoanUnpaidInBalance {
			interest: has.interest.minor(),
			more: has.more.map(Money::minor),
			about: day(has.about),
			never_paid: day(has.never_paid),
			short: has.short.map(|(amount, on)| LoanUnpaidShort {
				amount: amount.minor(),
				entry_date: on.to_string(),
			}),
		}
	}
}

fn loan_form(data: &BudgetData, form: core::LoanForm) -> LoanDetailsForm {
	LoanDetailsForm {
		in_balance: form.in_balance.into(),
		details: form.details.into(),
		is_on: form.tracked,
		has_payment: form.paid_in_register,
		bill: form.bill.map(|bill| LoanDetailsBill {
			amount: veritas_rules::usual_terms(data, &bill.id).map(|terms| terms.amount.minor()),
			date: day(data
				.schedules
				.get(&bill.id)
				.and_then(|schedule| schedule.next_date)),
			bill_id: bill.id.to_string(),
			is_paused: bill.paused,
		}),
		since: form.since.to_string(),
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestPayment {
	pub date: String,
	pub amount: i64,
}

fn payments(paid: &[core::RemovedPayment]) -> Vec<InterestPayment> {
	let paid = paid.iter().map(|paid| InterestPayment {
		date: paid.on.to_string(),
		amount: paid.amount.minor(),
	});
	paid.collect()
}

/// An interest entry's date and amount, above 0.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestFigure {
	pub date: String,
	pub amount: i64,
	/// v89. It is unpaid interest the person typed, not a period's.
	#[uniffi(default = false)]
	pub is_unpaid: bool,
}

impl From<core::Figure> for InterestFigure {
	fn from(figure: core::Figure) -> Self {
		InterestFigure {
			date: figure.on.to_string(),
			amount: figure.amount.minor(),
			is_unpaid: figure.is_unpaid,
		}
	}
}

/// An entry that gets another date, amount or both.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestChange {
	pub was: InterestFigure,
	pub now: InterestFigure,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum InterestKeptReason {
	Cleared,
	Reconciled,
	OwnAmount,
}

/// An entry that stays though the new setup would date or figure it
/// differently.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestKept {
	pub entry: InterestFigure,
	pub reason: InterestKeptReason,
}

/// What a change does to interest already on a loan, for the person to read
/// before it is saved (INT-6.15). Each list is oldest first.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestChanges {
	pub changed: Vec<InterestChange>,
	pub added: Vec<InterestFigure>,
	pub removed: Vec<InterestFigure>,
	pub kept: Vec<InterestKept>,
	/// How much more interest there is than before, below 0 when there is less.
	pub net: i64,
	/// Payments with no interest part in the days it stops covering. The
	/// balance reads low by what the lender charged in them.
	pub payments: Vec<InterestPayment>,
}

impl From<&core::InterestChanges> for InterestChanges {
	fn from(changes: &core::InterestChanges) -> Self {
		let figures = |of: &[core::Figure]| of.iter().copied().map(Into::into).collect();
		let changed = changes.changed.iter().map(|one| InterestChange {
			was: one.was.into(),
			now: one.now.into(),
		});
		let kept = changes.stays.iter().map(|one| InterestKept {
			entry: one.row.into(),
			reason: match one.why {
				core::Fixed::Cleared => InterestKeptReason::Cleared,
				core::Fixed::Reconciled => InterestKeptReason::Reconciled,
				core::Fixed::OwnFigure => InterestKeptReason::OwnAmount,
			},
		});
		InterestChanges {
			changed: changed.collect(),
			added: figures(&changes.added),
			removed: figures(&changes.removed),
			kept: kept.collect(),
			net: changes.net.minor(),
			payments: payments(&changes.payments),
		}
	}
}

/// Interest saving Loan details would add to the balance.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanInterestToAdd {
	/// The dates of the first entry and the last.
	pub first: String,
	pub last: String,
	pub total: i64,
}

/// What saving Loan details would do besides saving them.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanDetailsPreview {
	/// We'll add interest one last time, through this day.
	pub adds_through: Option<String>,
	/// The interest added right after saving. `nil` when there is none.
	pub adds: Option<LoanInterestToAdd>,
	/// As `InterestChanges.payments`.
	pub payments: Vec<InterestPayment>,
	/// What to show before saving, and to give back in `Command.interest`.
	/// `nil` when saving changes nothing already on the loan.
	pub changes: Option<InterestChanges>,
	/// v89.
	pub in_balance: LoanUnpaidInBalance,
}

/// v89. What a screen said beside its button, for `Command.interest` to hold
/// the change to.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
#[allow(
	clippy::large_enum_variant,
	reason = "lives only while one command is applied"
)]
pub enum InterestPreview {
	/// From `loanDetailsPreview`, for `saveLoanDetails`.
	LoanDetails { preview: LoanDetailsPreview },
	/// From `interestToAdd`, `nil` when the screen said it adds none.
	Adds { adds: Option<LoanInterestToAdd> },
}

fn details_preview(
	data: &BudgetData,
	account_id: &str,
	details: &LoanDetails,
	today: CivilDate,
) -> Result<LoanDetailsPreview, CoreError> {
	let account = account_of(account_id);
	let change = core::save_loan(data, &account, &details.core()?, today)?;
	let answers = (change.stays, change.removed.payments);
	let when = (today, now_ms());
	let (rows, changes) = core::with_changes(data, &account, change.rows, answers, when)?;
	let after = core::in_balance_after(data, &account, &rows, change.said_unpaid, today)?;
	Ok(LoanDetailsPreview {
		in_balance: after.into(),
		adds: to_add(&changes)?,
		adds_through: day(change.adds_through),
		payments: payments(&changes.payments),
		changes: changes.asks().then(|| InterestChanges::from(&changes)),
	})
}

fn to_add(changes: &core::InterestChanges) -> Result<Option<LoanInterestToAdd>, CoreError> {
	Ok(changes.adds()?.map(|adds| LoanInterestToAdd {
		first: adds.first.to_string(),
		last: adds.last.to_string(),
		total: adds.total.minor(),
	}))
}

/// A payment that already has interest for days a stretch covers.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanStretchOverlap {
	pub transaction_id: Option<String>,
	pub date: String,
	pub interest: i64,
	/// What built since the stretch ended.
	pub built: i64,
	/// The rest of its interest, already added in the stretch. It is
	/// `InterestToPrincipal.amount` when it goes to principal.
	pub counted_twice: i64,
}

/// Part of a payment's interest that goes to its principal instead.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestToPrincipal {
	pub transaction_id: String,
	pub amount: i64,
}

/// A second balance, to find a rate with.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InterestReading {
	pub balance: InterestBalance,
	/// The interest the bank shows. `nil` works it out.
	pub interest: Option<i64>,
}

impl InterestReading {
	fn core(&self) -> Result<core::Reading, CoreError> {
		Ok(core::Reading {
			look: self.balance.core()?,
			interest: self.interest.map(money),
		})
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FoundInterestRate {
	pub rate_e8: i64,
	pub basis: InterestBasis,
	/// How a loan's interest builds at this rate.
	pub method: Option<LoanInterestMethod>,
	/// Unusually high.
	pub is_high: bool,
}

impl From<core::FoundRate> for FoundInterestRate {
	fn from(found: core::FoundRate) -> Self {
		FoundInterestRate {
			rate_e8: found.rate_e8,
			basis: found.basis.into(),
			method: found.method.map(Into::into),
			is_high: found.high,
		}
	}
}

/// `interest` is what the second step's field shows.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum InterestAnswer {
	Rate {
		interest: i64,
		rate: FoundInterestRate,
	},
	/// Two rates fit a loan, its own kind's first.
	Either {
		interest: i64,
		first: FoundInterestRate,
		second: FoundInterestRate,
	},
	/// Two payments don't fit one rate, so this is the newer one's.
	Newer {
		interest: i64,
		rate: FoundInterestRate,
	},
	/// The balance grew less than the money recorded.
	LessThanRecorded {
		before: InterestBalance,
		recorded: i64,
		after: InterestBalance,
		missing: i64,
	},
	NoInterest,
	/// None has arrived since `since`. Try again after `after`.
	NotYet {
		since: String,
		after: String,
	},
	/// More than 100% a year, or 1,000% for a loan.
	OverAHundred,
}

fn answer(found: core::Finding, usual: veritas_domain::LoanMethod) -> InterestAnswer {
	match found {
		core::Finding::Rate { interest, rate } => InterestAnswer::Rate {
			interest: interest.minor(),
			rate: rate.into(),
		},
		core::Finding::Either {
			interest,
			daily,
			monthly,
		} => {
			let (first, second) = if usual == veritas_domain::LoanMethod::Monthly {
				(monthly, daily)
			} else {
				(daily, monthly)
			};
			InterestAnswer::Either {
				interest: interest.minor(),
				first: first.into(),
				second: second.into(),
			}
		}
		core::Finding::Newer { interest, rate } => InterestAnswer::Newer {
			interest: interest.minor(),
			rate: rate.into(),
		},
		core::Finding::LessThanRecorded {
			before,
			recorded,
			after,
			missing,
		} => InterestAnswer::LessThanRecorded {
			before: before.into(),
			recorded: recorded.minor(),
			after: after.into(),
			missing: missing.minor(),
		},
		core::Finding::NoInterest => InterestAnswer::NoInterest,
		core::Finding::NotYet { since, after } => InterestAnswer::NotYet {
			since: since.to_string(),
			after: after.to_string(),
		},
		core::Finding::TooHigh => InterestAnswer::OverAHundred,
	}
}

/// An answer about a loan's rate on Update all values.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum LoanRateAnswer {
	Still,
	/// From today.
	New {
		rate_e8: i64,
	},
	NeverAsk,
}

/// One row of Update all values' Loan rates.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountRateAnswer {
	pub account_id: String,
	pub answer: LoanRateAnswer,
}

pub(crate) fn answer_rates(
	data: &BudgetData,
	answers: &[AccountRateAnswer],
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	for one in answers {
		let answer = match one.answer {
			LoanRateAnswer::Still => core::RateAnswer::Still,
			LoanRateAnswer::New { rate_e8 } => core::RateAnswer::New(rate_e8),
			LoanRateAnswer::NeverAsk => core::RateAnswer::NeverAsk,
		};
		let account = AccountId::new(one.account_id.as_str());
		rows.extend(core::answer_rate(data, &account, answer, today)?);
	}
	Ok(rows)
}

/// Anything a person does about interest. `end` is `InterestEntry.end`, and
/// only an account's oldest entry can be answered: another is `Invalid`.
/// v89: `unpaid_id` is the entry's own, and `nil` for a period's.
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum InterestCommand {
	/// "Add", and "No, Add" beside a transaction that may be the interest.
	Add {
		account_id: String,
		end: String,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	/// "Edit…". `amount` is above 0, and `date` from the entry's first day
	/// through today.
	AddOwn {
		account_id: String,
		end: String,
		date: String,
		amount: i64,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	/// Every account's, or one's. It stops at an entry with a `candidate`,
	/// `reconciled_past` or `may_be_paid`.
	AddAll {
		account_id: Option<String>,
	},
	Skip {
		account_id: String,
		end: String,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	/// "Yes, That's It".
	Confirm {
		account_id: String,
		end: String,
		transaction_id: String,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	/// "Mark as Interest", on a row in the register.
	Mark {
		transaction_id: String,
	},
	/// `end` is `InterestRevision.end`.
	Keep {
		account_id: String,
		end: String,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	UseNew {
		account_id: String,
		end: String,
		#[uniffi(default = None)]
		unpaid_id: Option<String>,
	},
	/// "Always Add It". What already waits keeps waiting.
	AlwaysAdd {
		account_id: String,
	},
	SaveSavings {
		account_id: String,
		interest: SavingsInterest,
	},
	/// One already on that day is replaced.
	SetRate {
		account_id: String,
		rate: InterestRateDraft,
	},
	/// `from` names the rate to change.
	ReplaceRate {
		account_id: String,
		from: Option<String>,
		rate: InterestRateDraft,
	},
	DeleteRate {
		account_id: String,
		from: Option<String>,
	},
	/// It adds the interest its preview says it does, in the same step. So do
	/// the commands that change a rate or a stretch, `AlwaysAdd` and
	/// `SaveSavings`, when they make some due.
	SaveLoanDetails {
		account_id: String,
		details: LoanDetails,
	},
	/// Adds a stretch without `old`, deletes one without `stretch`. `old` is
	/// `LoanStretch.from`. `toPrincipal` corrects the payment its preview
	/// names, in the same step.
	SetStretch {
		account_id: String,
		old: Option<String>,
		stretch: Option<LoanStretch>,
		to_principal: Option<InterestToPrincipal>,
	},
	/// "Just This Once".
	JustThisOnce {
		account_id: String,
	},
	/// "Yes, Still Paying".
	StillPaying {
		account_id: String,
	},
	/// The first balance, and the day to ask for the next.
	StartFinding {
		account_id: String,
		balance: InterestBalance,
		ask_on: String,
	},
	StopFinding {
		account_id: String,
	},
	/// "Wait for the Next One".
	WaitForNext {
		account_id: String,
		reading: InterestReading,
		ask_on: String,
	},
	/// "Use {rate}%". It turns interest on: savings with what its form has,
	/// a loan with how its interest builds at that rate.
	UseFoundRate {
		account_id: String,
		rate: FoundInterestRate,
	},
	/// "Count in Net Profit".
	CountLostInterest,
}

fn account_of(id: &str) -> AccountId {
	AccountId::new(id)
}

/// The transactions an account had before a change to its interest.
pub(crate) struct Before {
	account: AccountId,
	rows: BTreeSet<TransactionId>,
	entries: BTreeMap<TransactionId, Booked>,
}

/// An entry of interest, as the toast names it.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Booked {
	/// The last day of its period, or its date for unpaid interest the person
	/// typed.
	end: CivilDate,
	is_unpaid: bool,
	date: CivilDate,
	amount: Money,
}

fn entries_on<'a>(
	data: &'a BudgetData,
	account: &'a AccountId,
) -> impl Iterator<Item = (TransactionId, Booked)> + 'a {
	let row = |id: &Option<TransactionId>| data.transactions.get(id.as_ref()?);
	let periods = data.periods_of(account).filter_map(move |period| {
		let row = row(&period.transaction)?;
		Some((row, period.end, false))
	});
	let typed = data
		.unpaid_of(account)
		.into_iter()
		.filter_map(move |figure| {
			let row = row(&figure.transaction)?;
			Some((row, row.date, true))
		});
	periods.chain(typed).map(|(row, end, is_unpaid)| {
		let booked = Booked {
			end,
			is_unpaid,
			date: row.date,
			amount: row.amount,
		};
		(row.id.clone(), booked)
	})
}

fn named(entries: impl Iterator<Item = Booked>) -> Option<InterestAdded> {
	let mut added = core::Added::default();
	for entry in entries {
		added.push(entry.end, entry.is_unpaid);
	}
	(!added.is_empty()).then(|| interest_added(&added))
}

impl Before {
	pub(crate) fn added(&self, data: &BudgetData) -> Option<InterestAdded> {
		let new = entries_on(data, &self.account).filter(|(row, _)| !self.rows.contains(row));
		named(new.map(|(_, entry)| entry))
	}

	/// The entries it moved, refigured or took out.
	pub(crate) fn changed(&self, data: &BudgetData) -> Option<InterestAdded> {
		let now: BTreeMap<_, _> = entries_on(data, &self.account).collect();
		let changed = self.entries.iter().filter_map(|(row, was)| {
			let is = now.get(row).unwrap_or(was);
			(now.get(row) != Some(was)).then_some(*is)
		});
		named(changed)
	}
}

/// The interest on each loan before something that isn't about its interest.
pub(crate) struct LoanStarts(BTreeMap<AccountId, Start>);

struct Start {
	/// The day its interest counts from.
	from: CivilDate,
	/// The last days of the periods added.
	added: BTreeSet<CivilDate>,
	unpaid: BTreeMap<UnpaidFigureId, Typed>,
}

/// Where unpaid interest the person typed stands.
struct Typed {
	day: CivilDate,
	/// Its entry's date.
	entry: Option<CivilDate>,
}

impl LoanStarts {
	pub(crate) fn of(data: &BudgetData) -> LoanStarts {
		let loans = data.account_interest.values().filter(|loan| loan.active);
		let starts = loans.map(|loan| {
			let start = Start {
				from: loan.accrue_from,
				added: added_periods(data, &loan.account).collect(),
				unpaid: typed_on(data, &loan.account).collect(),
			};
			(loan.account.clone(), start)
		});
		LoanStarts(starts.collect())
	}

	/// The months a payment added by moving a loan's start earlier (INT-4.1a),
	/// and the unpaid interest it brought back (INT-11.1).
	pub(crate) fn added(&self, data: &BudgetData) -> core::Added {
		let mut new = core::Added::default();
		for (account, was) in &self.0 {
			let now = data.account_interest.get(account);
			if now.is_some_and(|now| now.accrue_from < was.from) {
				let ends = added_periods(data, account);
				new.ends.extend(ends.filter(|end| !was.added.contains(end)));
			}
			let typed = typed_on(data, account).filter(|(id, _)| {
				let before = was.unpaid.get(id);
				before.is_none_or(|before| before.entry.is_none())
			});
			new.unpaid.extend(typed.filter_map(|(_, now)| now.entry));
		}
		new
	}

	/// The date an entry of unpaid interest moved to with its payment.
	pub(crate) fn moved_to(&self, data: &BudgetData) -> Option<CivilDate> {
		self.0.iter().find_map(|(account, was)| {
			typed_on(data, account).find_map(|(id, now)| {
				let was = was.unpaid.get(&id)?;
				let is_moved = was.day != now.day && was.entry? != now.entry?;
				is_moved.then_some(now.entry?)
			})
		})
	}
}

fn added_periods<'a>(
	data: &'a BudgetData,
	account: &'a AccountId,
) -> impl Iterator<Item = CivilDate> + 'a {
	let periods = data.periods_of(account);
	let added = periods.filter(|period| period.transaction.is_some());
	added.map(|period| period.end)
}

fn typed_on<'a>(
	data: &'a BudgetData,
	account: &AccountId,
) -> impl Iterator<Item = (UnpaidFigureId, Typed)> + 'a {
	data.unpaid_of(account).into_iter().map(|figure| {
		let typed = Typed {
			day: figure.day,
			entry: data.unpaid_row(figure).map(|row| row.date),
		};
		(figure.id.clone(), typed)
	})
}

impl InterestCommand {
	pub(crate) fn before(&self, data: &BudgetData) -> Option<Before> {
		let account = account_of(self.changes()?);
		let rows = data.transactions.values();
		let rows = rows.filter(|row| row.account == account);
		Some(Before {
			rows: rows.map(|row| row.id.clone()).collect(),
			entries: entries_on(data, &account).collect(),
			account,
		})
	}

	pub(crate) fn undo_name(&self, data: &BudgetData) -> UndoName {
		let is_on = |id: &str| data.tracked_interest(&account_of(id)).is_some();
		match self {
			InterestCommand::SaveSavings {
				account_id,
				interest,
			} => match (is_on(account_id), interest.is_on) {
				(false, _) => UndoName::TurnOnInterest,
				(true, false) => UndoName::TurnOffInterest,
				(true, true) => UndoName::EditInterest,
			},
			InterestCommand::UseFoundRate { account_id, .. } if !is_on(account_id) => {
				UndoName::TurnOnInterest
			}
			_ => self.usual_name(),
		}
	}

	pub(crate) fn usual_name(&self) -> UndoName {
		match self {
			InterestCommand::Add { .. }
			| InterestCommand::AddOwn { .. }
			| InterestCommand::AddAll { .. } => UndoName::AddInterest,
			InterestCommand::Skip { .. } => UndoName::SkipInterest,
			InterestCommand::Confirm { .. }
			| InterestCommand::Mark { .. }
			| InterestCommand::CountLostInterest => UndoName::MarkAsInterest,
			InterestCommand::Keep { .. } => UndoName::KeepInterest,
			InterestCommand::UseNew { .. } => UndoName::UpdateInterest,
			InterestCommand::AlwaysAdd { .. }
			| InterestCommand::SaveSavings { .. }
			| InterestCommand::StartFinding { .. }
			| InterestCommand::StopFinding { .. }
			| InterestCommand::WaitForNext { .. } => UndoName::EditInterest,
			InterestCommand::SetRate { .. } | InterestCommand::UseFoundRate { .. } => {
				UndoName::SetInterestRate
			}
			InterestCommand::ReplaceRate { .. } => UndoName::EditInterestRate,
			InterestCommand::DeleteRate { .. } => UndoName::DeleteInterestRate,
			InterestCommand::SaveLoanDetails { .. }
			| InterestCommand::SetStretch { .. }
			| InterestCommand::JustThisOnce { .. }
			| InterestCommand::StillPaying { .. } => UndoName::EditLoanDetails,
		}
	}

	/// The account whose interest this changes, which can make some due.
	fn changes(&self) -> Option<&str> {
		match self {
			InterestCommand::AlwaysAdd { account_id }
			| InterestCommand::SaveSavings { account_id, .. }
			| InterestCommand::SetRate { account_id, .. }
			| InterestCommand::ReplaceRate { account_id, .. }
			| InterestCommand::DeleteRate { account_id, .. }
			| InterestCommand::SaveLoanDetails { account_id, .. }
			| InterestCommand::SetStretch { account_id, .. }
			| InterestCommand::JustThisOnce { account_id }
			| InterestCommand::StillPaying { account_id }
			| InterestCommand::UseFoundRate { account_id, .. } => Some(account_id),
			_ => None,
		}
	}

	/// `shown` is what the person was shown, so nothing else on the loan
	/// changes. `previewed` is what the screen said beside its button.
	pub(crate) fn plan(
		&self,
		data: &BudgetData,
		today: &str,
		shown: Option<&InterestChanges>,
		previewed: Option<&InterestPreview>,
	) -> Result<Vec<Row>, CoreError> {
		let today = civil_date(today)?;
		let moved_on = |why: &str| Err(CoreError::Invalid(why.to_owned()));
		if let Some(previewed) = previewed
			&& self.previewed_as(previewed, data, today)?.as_ref() != Some(previewed)
		{
			return moved_on(core::words::ADDS_MOVED_ON);
		}
		let (rows, changes) = self.planned(data, today)?;
		match (&changes, shown) {
			(None, Some(_)) => moved_on(core::words::CHANGES_GONE),
			(now, was) if now.as_ref() != was => moved_on(core::words::CHANGES_MOVED_ON),
			_ => Ok(rows),
		}
	}

	/// What the screen that said `shown` would say now. `None` when this isn't a
	/// command that screen can send.
	fn previewed_as(
		&self,
		shown: &InterestPreview,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<Option<InterestPreview>, CoreError> {
		Ok(match (shown, self) {
			(
				InterestPreview::LoanDetails { .. },
				InterestCommand::SaveLoanDetails {
					account_id,
					details,
				},
			) => Some(InterestPreview::LoanDetails {
				preview: details_preview(data, account_id, details, today)?,
			}),
			(InterestPreview::LoanDetails { .. }, _) => None,
			(InterestPreview::Adds { .. }, _) => Some(InterestPreview::Adds {
				adds: self.adds(data, today)?,
			}),
		})
	}

	fn adds(
		&self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<Option<LoanInterestToAdd>, CoreError> {
		let (_, changes) = self.worked_out(data, today)?;
		changes.map_or(Ok(None), |changes| to_add(&changes))
	}

	/// What it writes, and what the person has to see first.
	fn planned(
		&self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<(Vec<Row>, Option<InterestChanges>), CoreError> {
		let (rows, changes) = self.worked_out(data, today)?;
		// Loan details warns of those payments beside its Save button.
		let is_stretch = matches!(self, InterestCommand::SetStretch { .. });
		let shown = changes
			.filter(|changes| changes.asks() || is_stretch && !changes.payments.is_empty())
			.map(|changes| InterestChanges::from(&changes));
		Ok((rows, shown))
	}

	/// What it writes, and all that does to the interest of an account whose
	/// setup it changes.
	fn worked_out(
		&self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<(Vec<Row>, Option<core::InterestChanges>), CoreError> {
		let Answer { rows, setup } = self.answered(data, today)?;
		let Some(account) = self.changes().map(account_of) else {
			return Ok((rows, None));
		};
		let when = (today, now_ms());
		let Some(setup) = setup else {
			return Ok((core::with_due(data, &account, rows, when.0, when.1)?, None));
		};
		let (rows, changes) = core::with_changes(data, &account, rows, setup, when)?;
		Ok((rows, Some(changes)))
	}

	fn answered(&self, data: &BudgetData, today: CivilDate) -> Result<Answer, CoreError> {
		let rows = match self {
			InterestCommand::SaveLoanDetails {
				account_id,
				details,
			} => {
				let account = account_of(account_id);
				return core::save_loan(data, &account, &details.core()?, today).map(Answer::from);
			}
			InterestCommand::SetStretch {
				account_id,
				old,
				stretch,
				to_principal,
			} => {
				let account = account_of(account_id);
				let mut change = span_change(data, &account, old, stretch, today)?;
				if let Some(moved) = to_principal {
					change.rows.extend(core::move_to_principal(
						data,
						&account,
						&TransactionId::new(moved.transaction_id.as_str()),
						money(moved.amount),
					)?);
				}
				return Ok(Answer {
					rows: change.rows,
					setup: Some((change.stays, change.removed.payments)),
				});
			}
			InterestCommand::UseFoundRate { account_id, rate } => {
				let found = core::FoundRate {
					rate_e8: rate.rate_e8,
					basis: rate.basis.into(),
					method: rate.method.map(Into::into),
					high: rate.is_high,
				};
				let account = account_of(account_id);
				return core::use_found(data, &account, &found, today).map(Answer::from);
			}
			InterestCommand::Add {
				account_id,
				end,
				unpaid_id,
			} => core::add(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				today,
				now_ms(),
			)
			.map(|answered| answered.rows),
			InterestCommand::AddOwn {
				account_id,
				end,
				date,
				amount,
				unpaid_id,
			} => core::add_own(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				civil_date(date)?,
				money(*amount),
				today,
				now_ms(),
			)
			.map(|answered| answered.rows),
			InterestCommand::AddAll { account_id } => {
				let account = account_id.as_deref().map(account_of);
				core::add_all(data, account.as_ref(), today, now_ms()).map(|answered| answered.rows)
			}
			InterestCommand::Skip {
				account_id,
				end,
				unpaid_id,
			} => core::skip(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				today,
			),
			InterestCommand::Confirm {
				account_id,
				end,
				transaction_id,
				unpaid_id,
			} => core::confirm(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				&TransactionId::new(transaction_id.as_str()),
				today,
			),
			InterestCommand::Mark { transaction_id } => {
				core::mark(data, &TransactionId::new(transaction_id.as_str()), today)
			}
			InterestCommand::Keep {
				account_id,
				end,
				unpaid_id,
			} => core::keep(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				today,
			),
			InterestCommand::UseNew {
				account_id,
				end,
				unpaid_id,
			} => core::use_new(
				data,
				&account_of(account_id),
				&Named::new(end, unpaid_id)?,
				today,
			),
			InterestCommand::AlwaysAdd { account_id } => {
				core::always_add(data, &account_of(account_id), today)
			}
			InterestCommand::SaveSavings {
				account_id,
				interest,
			} => core::save_savings(data, &account_of(account_id), &interest.core()?, today),
			InterestCommand::SetRate { account_id, rate } => {
				core::set_rate(data, &account_of(account_id), &rate.core()?, today)
			}
			InterestCommand::ReplaceRate {
				account_id,
				from,
				rate,
			} => core::replace_rate(
				data,
				&account_of(account_id),
				date(from.as_deref())?,
				&rate.core()?,
				today,
			),
			InterestCommand::DeleteRate { account_id, from } => {
				core::delete_rate(data, &account_of(account_id), date(from.as_deref())?)
			}
			InterestCommand::JustThisOnce { account_id } => {
				core::just_this_once(data, &account_of(account_id), today)
			}
			InterestCommand::StillPaying { account_id } => {
				core::still_paying(data, &account_of(account_id), today)
			}
			InterestCommand::StartFinding {
				account_id,
				balance,
				ask_on,
			} => core::start_finding(
				data,
				&account_of(account_id),
				balance.core()?,
				civil_date(ask_on)?,
				today,
			),
			InterestCommand::StopFinding { account_id } => {
				Ok(core::stop_finding(data, &account_of(account_id)))
			}
			InterestCommand::WaitForNext {
				account_id,
				reading,
				ask_on,
			} => core::wait_for_next(
				data,
				&account_of(account_id),
				&reading.core()?,
				civil_date(ask_on)?,
				today,
			),
			InterestCommand::CountLostInterest => core::count_lost_interest(data, today),
		}?;
		Ok(Answer { rows, setup: None })
	}
}

/// Which entry a command answers.
struct Named {
	end: CivilDate,
	unpaid: Option<UnpaidFigureId>,
}

impl Named {
	fn new(end: &str, unpaid_id: &Option<String>) -> Result<Named, CoreError> {
		Ok(Named {
			end: civil_date(end)?,
			unpaid: unpaid_id.as_deref().map(UnpaidFigureId::new),
		})
	}
}

impl<'a> From<&'a Named> for core::EntryKey<'a> {
	fn from(named: &'a Named) -> Self {
		core::EntryKey {
			end: named.end,
			unpaid: named.unpaid.as_ref(),
		}
	}
}

/// What a command writes before anything it makes due.
struct Answer {
	rows: Vec<Row>,
	/// `None` when it leaves the account's setup alone.
	setup: Option<(Vec<core::Stays>, Vec<core::RemovedPayment>)>,
}

impl From<core::LoanChange> for Answer {
	fn from(change: core::LoanChange) -> Self {
		Answer {
			rows: change.rows,
			setup: Some((change.stays, change.removed.payments)),
		}
	}
}

fn span_change(
	data: &BudgetData,
	account: &AccountId,
	old: &Option<String>,
	stretch: &Option<LoanStretch>,
	today: CivilDate,
) -> Result<core::SpanChange, CoreError> {
	let new = stretch.as_ref().map(LoanStretch::core).transpose()?;
	core::set_span(data, account, date(old.as_deref())?, new, today)
}

fn date(text: Option<&str>) -> Result<Option<CivilDate>, CoreError> {
	text.map(civil_date).transpose()
}

fn day(date: Option<CivilDate>) -> Option<String> {
	date.map(|date| date.to_string())
}

fn magnitude(amount: Money) -> Result<i64, CoreError> {
	amount.checked_abs().map(Money::minor)
}

fn count(of: usize) -> u32 {
	u32::try_from(of).unwrap_or(u32::MAX)
}

/// What a rate field holds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum InterestRateText {
	Rate {
		rate_e8: i64,
	},
	NotANumber,
	/// Below 0 or above 100, or above 1,000 for a loan.
	OutOfRange,
	/// More than 5.
	TooManyDecimals,
}

/// v87. Reads a savings account's typed percentage: `4.4`, `4,4` and `4.40%`
/// are 4400000.
#[uniffi::export]
pub fn read_interest_rate(text: String) -> InterestRateText {
	read_rate(&text, veritas_domain::MAX_SAVINGS_RATE_E8)
}

/// v89. [`read_interest_rate`] for a loan, which can charge up to 1,000%.
#[uniffi::export]
pub fn read_loan_rate(text: String) -> InterestRateText {
	read_rate(&text, veritas_domain::MAX_LOAN_RATE_E8)
}

/// v89. Whether a loan's rate is high enough to ask about before saving it.
#[uniffi::export]
pub fn loan_rate_needs_confirming(rate_e8: i64) -> bool {
	veritas_domain::is_high_loan_rate(rate_e8)
}

fn read_rate(text: &str, most: i64) -> InterestRateText {
	use veritas_domain::RateProblem;
	match veritas_domain::parse_rate(text, most) {
		Ok(rate_e8) => InterestRateText::Rate { rate_e8 },
		Err(RateProblem::NotANumber) => InterestRateText::NotANumber,
		Err(RateProblem::OutOfRange) => InterestRateText::OutOfRange,
		Err(RateProblem::TooManyDecimals) => InterestRateText::TooManyDecimals,
	}
}

/// v87. A rate without its percent sign, as every screen writes it: `4.40`,
/// `4.625`, `0`.
#[uniffi::export]
pub fn interest_rate_text(rate_e8: i64, style: NumberStyle) -> String {
	let point = match style {
		NumberStyle::DotComma | NumberStyle::SpaceComma => ',',
		NumberStyle::CommaDot | NumberStyle::ApostropheDot | NumberStyle::CommaDotIn => '.',
	};
	veritas_domain::rate_text(rate_e8, point)
}

/// v87. The APY of a savings account's interest rate.
#[uniffi::export]
pub fn interest_rate_apy(
	rate_e8: i64,
	compounds: InterestCompounds,
	arrives: InterestArrives,
) -> Result<i64, FfiError> {
	guard(|| {
		let compounds: veritas_domain::SavingsCompounding = compounds.into();
		veritas_domain::apy_from_rate(rate_e8, compounds.a_year(arrives.into()))
	})
}

#[uniffi::export]
impl Session {
	/// v87. Everything an account's page shows about its interest.
	pub fn account_interest(
		&self,
		account_id: String,
		today: String,
	) -> Result<AccountInterest, FfiError> {
		self.core.call(|session| {
			account_interest(
				session.data()?,
				&account_of(&account_id),
				civil_date(&today)?,
			)
		})
	}

	/// v87. What waits on every account. Read it once a page.
	pub fn interest_overview(&self, today: String) -> Result<InterestOverview, FfiError> {
		self.core
			.call(|session| overview(session.data()?, civil_date(&today)?))
	}

	/// v87, INT-4.1b. Whether saving this transaction would count a loan's
	/// interest a second time, and how it is counted already. It blocks
	/// nothing. `editing_id` is the transaction the draft replaces.
	pub fn interest_counted_elsewhere(
		&self,
		draft: TransactionDraft,
		editing_id: Option<String>,
	) -> Result<Option<InterestCountedElsewhere>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let (payees, draft) = crate::accounts::draft(data, &draft)?;
			let with = veritas_session::writes::applied(data, &payees);
			let editing = editing_id.as_deref().map(TransactionId::new);
			let found = core::counted_elsewhere(&with, &draft, editing.as_ref())?;
			Ok(found.map(Into::into))
		})
	}

	/// v87. All Rates, with a loan's stretches.
	pub fn interest_rates(&self, account_id: String) -> Result<InterestRates, FfiError> {
		self.core
			.call(|session| interest_rates(session.data()?, &account_of(&account_id)))
	}

	/// v87. Loan details as the form opens. `Invalid` on an account that isn't
	/// an open loan off budget.
	pub fn loan_details(
		&self,
		account_id: String,
		today: String,
	) -> Result<LoanDetailsForm, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let form = core::loan_form(data, &account_of(&account_id), civil_date(&today)?)?;
			Ok(loan_form(data, form))
		})
	}

	/// v87. What saving Loan details would do. Its errors are the command's.
	pub fn loan_details_preview(
		&self,
		account_id: String,
		details: LoanDetails,
		today: String,
	) -> Result<LoanDetailsPreview, FfiError> {
		self.core.call(|session| {
			details_preview(session.data()?, &account_id, &details, civil_date(&today)?)
		})
	}

	/// v89. What the command does to interest already on a loan, for the person
	/// to read before it runs. Its errors are the command's. `nil` when there is
	/// nothing to ask, and always for one that doesn't change a loan's setup.
	pub fn interest_changes(
		&self,
		command: InterestCommand,
		today: String,
	) -> Result<Option<InterestChanges>, FfiError> {
		self.core.call(|session| {
			let planned = command.planned(session.data()?, civil_date(&today)?);
			planned.map(|(_, changes)| changes)
		})
	}

	/// v89. The interest `setStretch`, `useFoundRate` or `saveLoanDetails` would
	/// add, worked out as `interestChanges` is. Its errors are the command's. `nil`
	/// when it adds none, and always for any other command.
	pub fn interest_to_add(
		&self,
		command: InterestCommand,
		today: String,
	) -> Result<Option<LoanInterestToAdd>, FfiError> {
		self.core
			.call(|session| command.adds(session.data()?, civil_date(&today)?))
	}

	/// v89. The payment `setStretch` would count interest twice in.
	pub fn loan_stretch_overlap(
		&self,
		account_id: String,
		old: Option<String>,
		stretch: Option<LoanStretch>,
		today: String,
	) -> Result<Option<LoanStretchOverlap>, FfiError> {
		self.core.call(|session| {
			let change = span_change(
				session.data()?,
				&account_of(&account_id),
				&old,
				&stretch,
				civil_date(&today)?,
			)?;
			Ok(change.overlap.map(|overlap| LoanStretchOverlap {
				transaction_id: overlap.payment.map(|id| id.to_string()),
				date: overlap.date.to_string(),
				interest: overlap.interest.minor(),
				built: overlap.built.minor(),
				counted_twice: overlap.counted_twice.minor(),
			}))
		})
	}

	/// v87. Whether "Don't Know the Rate?" can help with the account.
	pub fn can_find_interest_rate(
		&self,
		account_id: String,
		today: String,
	) -> Result<bool, FfiError> {
		self.core.call(|session| {
			Ok(core::can_find_rate(
				session.data()?,
				&account_of(&account_id),
				civil_date(&today)?,
			))
		})
	}

	/// v87. When to ask for the next balance after one read on `from`.
	pub fn interest_ask_date(
		&self,
		account_id: String,
		from: String,
		today: String,
	) -> Result<String, FfiError> {
		self.core.call(|session| {
			core::ask_on(
				session.data()?,
				&account_of(&account_id),
				civil_date(&from)?,
				civil_date(&today)?,
			)
			.map(|date| date.to_string())
		})
	}

	/// v87. The rate two balances give. It saves nothing.
	pub fn find_interest_rate(
		&self,
		account_id: String,
		reading: InterestReading,
		today: String,
	) -> Result<InterestAnswer, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let account = account_of(&account_id);
			let today = civil_date(&today)?;
			let found = core::work_out(data, &account, &reading.core()?, today)?;
			Ok(answer(found, core::method_of(data, &account)))
		})
	}

	/// v87. How many rows look like interest we added to a loan that Net
	/// Profit isn't counting, after a trip through Actual lost their records.
	pub fn lost_loan_interest(&self) -> Result<u32, FfiError> {
		self.core
			.call(|session| Ok(count(core::lost_loan_interest(session.data()?).len())))
	}
}
