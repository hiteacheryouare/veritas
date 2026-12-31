//! Loans (R-DEBT-1, R-DEBT-2, docs/finance/debt.md DEBT-1..6): their terms,
//! the payment wizard's arithmetic and pre-fill, and the split a payment is
//! stored as.

use std::collections::BTreeMap;

use chrono::Days;
use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AccountMetaRow, AccountRate, AccountRateRow, BudgetData,
	CategoryId, CategoryKind, CivilDate, CoreError, LoanPart, LoanPaymentPart, LoanPaymentPartId,
	LoanTerms, MAX_LOAN_RATE_E8, Money, RateBasis, Row, ScheduleId, SplitRole, Transaction,
	TransactionId, month_interest,
};
use veritas_engine::{BudgetEditor, EnvelopeSheet, currency_text};
use veritas_rules::{
	CountedTwice, Joins, LinkedRows, NoPrefill, OtherSide, PaidLine, Prefill, PrefillFor, RuleBook,
	Sides,
};

use crate::accounts::live_account;
use crate::transactions::{
	self, Draft, Line, Planned, alive, children, payee_named, register_order, storable,
	transfer_payee,
};
use crate::transfers::{TransferPurpose, only_envelope};

/// Terms as stored: amounts storable, the day 1 to 31, a blank lender none.
pub fn checked_terms(terms: &LoanTerms) -> Result<LoanTerms, CoreError> {
	if terms
		.rate_e8
		.is_some_and(|rate| !(0..=MAX_LOAN_RATE_E8).contains(&rate))
	{
		return Err(CoreError::Invalid(
			crate::interest::words::LOAN_RATE_RANGE.to_owned(),
		));
	}
	if let Some(payment) = terms.payment {
		if payment.is_negative() {
			return Err(CoreError::Invalid(
				"The payment can't be negative.".to_owned(),
			));
		}
		storable(payment)?;
	}
	if terms
		.payment_day
		.is_some_and(|day| !(1..=31).contains(&day))
	{
		return Err(CoreError::Invalid(
			"Choose a payment day from 1 to 31.".to_owned(),
		));
	}
	Ok(LoanTerms {
		lender: terms
			.lender
			.as_deref()
			.map(str::trim)
			.filter(|lender| !lender.is_empty())
			.map(str::to_owned),
		..terms.clone()
	})
}

/// The account's balance at the end of `date`: live rows, split parents left out.
pub fn balance_on(
	data: &BudgetData,
	account: &AccountId,
	date: CivilDate,
) -> Result<Money, CoreError> {
	let mut balance = Money::ZERO;
	for row in data.transactions.values() {
		if &row.account == account
			&& row.date <= date
			&& row.split != SplitRole::Parent
			&& alive(data, row)
		{
			balance = balance.checked_add(row.amount)?;
		}
	}
	Ok(balance)
}

/// The day the account last stopped owing, or `None` while it owes or when it
/// never did.
pub fn paid_off_on(data: &BudgetData, account: &AccountId) -> Result<Option<CivilDate>, CoreError> {
	let mut days = std::collections::BTreeMap::new();
	for row in data.transactions.values() {
		if &row.account == account && row.split != SplitRole::Parent && alive(data, row) {
			let (charged, paid) = days.entry(row.date).or_insert((Money::ZERO, Money::ZERO));
			let side = if row.amount.is_negative() {
				charged
			} else {
				paid
			};
			*side = side.checked_add(row.amount)?;
		}
	}
	let mut balance = Money::ZERO;
	let mut paid_off = None;
	for (date, (charged, paid)) in days {
		balance = balance.checked_add(charged)?;
		let owed = balance.is_negative();
		balance = balance.checked_add(paid)?;
		if balance.is_negative() {
			paid_off = None;
		} else if owed {
			paid_off = Some(date);
		}
	}
	Ok(paid_off)
}

/// Off budget and a liability by docs/finance/statements.md ST-9.1, as of
/// `today`: the sidebar's Loans group (ST-9.2).
pub fn in_loans(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let found = live_account(data, account)?;
	if !found.off_budget {
		return Ok(false);
	}
	let balance = balance_on(data, account, today)?;
	Ok(crate::overview::placement(data, account, balance).0)
}

/// The loan's terms, or `None` when ST-9.1 doesn't place the account in Loans.
pub fn loan_terms(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<LoanTerms>, CoreError> {
	if !in_loans(data, account, today)? {
		return Ok(None);
	}
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	Ok(Some(LoanTerms {
		rate_e8: data.rate_on(account, today),
		payment: meta.loan_payment,
		payment_day: meta.loan_payment_day,
		lender: meta.lender,
	}))
}

/// Replaces the loan's terms; a `None` field clears it. A changed rate
/// corrects the one in effect today, and adds the interest that makes due. An
/// on-budget account, or one pinned as an asset, takes no terms.
pub fn set_loan_terms(
	data: &BudgetData,
	account: &AccountId,
	terms: &LoanTerms,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let found = live_account(data, account)?;
	crate::wallet::refuse_card(data, account, crate::wallet::NO_LOAN_DETAILS)?;
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	if !found.off_budget || meta.kind == Some(AccountKind::Asset) {
		return Err(CoreError::Invalid(
			"Only an off-budget loan account has loan terms.".to_owned(),
		));
	}
	let terms = checked_terms(terms)?;
	let in_effect = data.rate_entry_on(account, today);
	if data.tracked_interest(account).is_some() {
		let change = crate::interest::change_loan(data, account, today, |details| {
			if terms.rate_e8 != in_effect.map(|rate| rate.rate_e8) {
				details.rate_e8 = terms.rate_e8;
			}
			details.payment = terms.payment;
			details.payment_day = terms.payment_day;
			details.lender = terms.lender;
		})?;
		if !change.removed.dates.is_empty() || !change.reworked.is_empty() {
			let refusal = crate::interest::words::REMOVES_INTEREST;
			return Err(CoreError::Invalid(refusal.to_owned()));
		}
		return crate::interest::with_due(data, account, change.rows, today, now_ms);
	}
	let from = in_effect.and_then(|rate| rate.from);
	let put = |from, value| {
		Row::AccountRate(AccountRateRow {
			account: account.clone(),
			from,
			value,
		})
	};
	let mut rows = Vec::new();
	match terms.rate_e8 {
		None => rows.extend(data.rates_of(account).map(|rate| put(rate.from, None))),
		Some(rate_e8) if in_effect.map(|rate| rate.rate_e8) != Some(rate_e8) => {
			let rate = AccountRate {
				account: account.clone(),
				from,
				rate_e8,
				basis: RateBasis::Nominal,
				waives_unpaid: in_effect.is_some_and(|rate| rate.waives_unpaid),
			};
			rows.push(put(from, Some(rate)));
		}
		Some(_) => {}
	}
	rows.push(Row::AccountMeta(AccountMetaRow {
		account: account.clone(),
		meta: AccountMeta {
			kind: meta.kind.or(terms.rate_e8.map(|_| AccountKind::Liability)),
			loan_payment: terms.payment,
			loan_payment_day: terms.payment_day,
			lender: terms.lender,
			label: meta.label.clone(),
			..Default::default()
		},
	}));
	Ok(rows)
}

fn day_before(date: CivilDate) -> Result<CivilDate, CoreError> {
	date.naive()
		.checked_sub_days(Days::new(1))
		.map(CivilDate::from)
		.ok_or_else(|| CoreError::Invalid("That date is out of range.".to_owned()))
}

/// DEBT-1: what is owed the day before `date`, over all live rows, never
/// below 0 (an overpaid loan owes nothing).
pub fn outstanding(
	data: &BudgetData,
	loan: &AccountId,
	date: CivilDate,
) -> Result<Money, CoreError> {
	let owed = balance_on(data, loan, day_before(date)?)?.checked_neg()?;
	Ok(owed.max(Money::ZERO))
}

/// One payment's parts as typed (DEBT-2): all at least 0.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Parts {
	pub total: Money,
	pub interest: Money,
	pub escrow: Money,
	pub fees: Money,
}

impl Parts {
	/// DEBT-2.1: the remainder, so no cent goes missing. Negative is DEBT-2.2.
	pub fn principal(&self) -> Result<Money, CoreError> {
		for part in [self.total, self.interest, self.escrow, self.fees] {
			if part.is_negative() {
				return Err(CoreError::Invalid(PARTS_GO_ONE_WAY.to_owned()));
			}
			storable(part)?;
		}
		self.total
			.checked_sub(self.interest)?
			.checked_sub(self.escrow)?
			.checked_sub(self.fees)
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaymentProblem {
	/// DEBT-2.2: interest, escrow and fees together are more than the
	/// payment. Blocks saving.
	PaymentTooSmall { short_by: Money },
	/// DEBT-2.3: principal is more than what is owed. A warning.
	PaysOff { credit: Money },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaymentPreview {
	pub principal: Money,
	pub outstanding: Money,
	/// DEBT-4's hint, when the rate is set and its interest isn't being kept
	/// track of.
	pub estimate: Option<Money>,
	/// What a tracked loan's interest is due to be (INT-4.2).
	pub due: Option<InterestDue>,
	pub rate_e8: Option<i64>,
	pub problem: Option<PaymentProblem>,
	/// What `fund_principal` would budget for this principal (A.6).
	pub principal_funding: Money,
	/// The same before the clamp to To Budget.
	pub principal_funding_asked: Money,
	/// More than one of the loan's own transactions could be this payment.
	pub asks: Option<OtherSide>,
	/// The same, when the draft already says which.
	pub answered: Option<OtherSide>,
}

/// The interest a payment to a tracked loan starts with, and what is wrong
/// with the figure typed over it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterestDue {
	/// `None` leaves it blank.
	pub interest: Option<Money>,
	pub why_blank: Option<NoPrefill>,
	/// Interest typed that was already counted when it was added (INT-4.1e).
	pub counted_twice: Option<CountedTwice>,
}

fn prefill(
	linked: &LinkedRows,
	loan: &AccountId,
	on: CivilDate,
	edits: Option<&TransactionId>,
	today: CivilDate,
) -> Result<Option<Prefill>, CoreError> {
	if linked.budget().tracked_interest(loan).is_none() {
		return Ok(None);
	}
	let payment = PrefillFor {
		loan,
		on,
		bill: None,
		edits,
	};
	Prefill::new(linked, payment, today)
}

impl Parts {
	/// What escrow and fees leave for interest.
	fn room(&self) -> Result<Money, CoreError> {
		let left = self
			.total
			.checked_sub(self.escrow)?
			.checked_sub(self.fees)?;
		Ok(left.max(Money::ZERO))
	}
}

fn interest_due(
	data: &BudgetData,
	draft: &PaymentDraft,
	today: CivilDate,
) -> Result<Option<InterestDue>, CoreError> {
	let found = prefill(
		&LinkedRows::new(data),
		&draft.loan,
		draft.date,
		replaces(data, draft),
		today,
	)?;
	let room = draft.parts.room()?;
	let principal = draft.parts.principal()?;
	Ok(found.map(|found| InterestDue {
		interest: found.interest(room),
		why_blank: found.due.err(),
		counted_twice: found.counted_twice(draft.parts.interest, principal),
	}))
}

fn loan_account(data: &BudgetData, loan: &AccountId, date: CivilDate) -> Result<(), CoreError> {
	if !in_loans(data, loan, date)? {
		return Err(CoreError::Invalid(
			"That account isn't a loan, so choose an off-budget account you owe on.".to_owned(),
		));
	}
	Ok(())
}

/// What a draft would come to, saved or not. It may still miss what saving
/// needs, such as an envelope.
pub fn payment_preview(
	data: &BudgetData,
	draft: &PaymentDraft,
	today: CivilDate,
) -> Result<PaymentPreview, CoreError> {
	let (loan, date) = (&draft.loan, draft.date);
	loan_account(data, loan, date)?;
	let principal = draft.parts.principal()?;
	let sides = other_sides(data, draft)?;
	let tracks_cards = data.cards.values().any(|card| !card.kind.is_face());
	let given = if tracks_cards && sides.asks.is_empty() {
		written(data, draft, &RuleBook::new(data), today, 0.0)
			.and_then(|(rows, id)| card_gives(data, &rows, &id, today))
			.unwrap_or(Money::ZERO)
	} else {
		Money::ZERO
	};
	let asked = principal_funding_asked(principal.checked_sub(given)?);
	let outstanding = outstanding(data, loan, date)?;
	let rate_e8 = data.rate_on(loan, date);
	let due = interest_due(data, draft, today)?;
	let estimate = rate_e8
		.filter(|_| due.is_none())
		.map(|rate| month_interest(outstanding, rate, data.format.smallest_unit()))
		.transpose()?;
	let problem = if principal.is_negative() {
		Some(PaymentProblem::PaymentTooSmall {
			short_by: principal.checked_neg()?,
		})
	} else if principal > outstanding {
		Some(PaymentProblem::PaysOff {
			credit: principal.checked_sub(outstanding)?,
		})
	} else {
		None
	};
	Ok(PaymentPreview {
		principal,
		outstanding,
		estimate,
		due,
		rate_e8,
		problem,
		principal_funding: principal_funding(data, date, asked)?,
		principal_funding_asked: asked,
		asks: sides.asks.into_iter().next(),
		answered: sides.answered.into_iter().next(),
	})
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PaymentDefaults {
	pub from: Option<AccountId>,
	pub total: Option<Money>,
	pub interest: Option<Money>,
	pub escrow: Option<Money>,
	pub principal_category: Option<CategoryId>,
	pub interest_category: Option<CategoryId>,
	pub escrow_category: Option<CategoryId>,
}

/// The last payment into `loan` (DEBT-3 source 1): its split and its
/// principal line. Its other parts are read only through D76's mapping.
struct LastPayment<'a> {
	parent: &'a Transaction,
	principal: &'a Transaction,
}

fn kind_of(data: &BudgetData, row: &Transaction) -> Option<CategoryKind> {
	let category = row.category.as_ref()?;
	let category = data.resolve_category(category).unwrap_or(category);
	data.categories
		.get(category)
		.filter(|c| !c.tombstone)
		.map(|c| data.category_kind(&c.id))
}

/// Whether a line is recorded as part of what a payment pays another loan.
fn is_anothers(data: &BudgetData, line: &Transaction, loan: &AccountId) -> bool {
	let mut parts = data.loan_payment_parts.values();
	parts.any(|part| {
		part.line == line.id
			&& part.loan.as_ref().is_some_and(|of| of != loan)
			&& data.loan_part_line(part).is_some()
	})
}

fn last_payment<'a>(data: &'a BudgetData, loan: &AccountId) -> Option<LastPayment<'a>> {
	let mut legs: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| &row.account == loan && row.transfer.is_some() && alive(data, row))
		.collect();
	legs.sort_by(|a, b| register_order(a, b));
	legs.into_iter().find_map(|leg| {
		let principal = data
			.transactions
			.get(leg.transfer.as_ref()?)
			.filter(|line| alive(data, line) && line.amount.is_negative())?;
		if kind_of(data, principal) != Some(CategoryKind::DebtPrincipal) {
			return None;
		}
		// A plain transfer is a principal-only payment, its own "split".
		let parent = match &principal.split {
			SplitRole::Child { parent } => data.transactions.get(parent)?,
			SplitRole::None => principal,
			SplitRole::Parent => return None,
		};
		let on_budget = data
			.accounts
			.get(&parent.account)
			.is_some_and(|a| !a.off_budget);
		if !on_budget {
			return None;
		}
		Some(LastPayment { parent, principal })
	})
}

/// DEBT-3 with D76. From the last payment: its paying account, principal
/// line and the parts the wizard recorded for it. Interest is the mapped
/// interest line or blank, escrow the mapped escrow line or 0, fees never
/// pre-fill, and the total is `principal_last + interest + escrow`. With no
/// usable mapping (a payment made in Actual, imported or older) no expense
/// line is read, never by position: the loan's payment is the total, with
/// interest blank and escrow 0, and only the account and principal category
/// come from the last payment. A last payment with no expense lines at all
/// (principal only, however it was made) needs no mapping: its principal is
/// the total, interest blank and escrow 0 (L-5e). With no last payment, the loan's payment the
/// same way, else nothing. Then principal is capped at what is owed the day
/// before `today`, a blank interest counting as 0, shrinking the total.
pub fn payment_defaults(
	data: &BudgetData,
	loan: &AccountId,
	today: CivilDate,
) -> Result<PaymentDefaults, CoreError> {
	defaults_with(data, &LinkedRows::new(data), loan, today)
}

pub(crate) fn defaults_with(
	data: &BudgetData,
	linked: &LinkedRows,
	loan: &AccountId,
	today: CivilDate,
) -> Result<PaymentDefaults, CoreError> {
	loan_account(data, loan, today)?;
	let owed = outstanding(data, loan, today)?;
	let usual = data.account_meta.get(loan).and_then(|m| m.loan_payment);
	let from_terms = PaymentDefaults {
		total: usual,
		escrow: usual.map(|_| Money::ZERO),
		principal_category: only_envelope(data, TransferPurpose::Debt)?,
		..PaymentDefaults::default()
	};
	let offered = |category: &Option<CategoryId>| category.clone().filter(|id| data.can_choose(id));
	let mut defaults = match last_payment(data, loan) {
		Some(last) => {
			let parts = data.loan_payment_parts_for(&last.parent.id, loan);
			let line = |wanted: LoanPart| {
				parts
					.iter()
					.find(|(part, _)| *part == wanted)
					.map(|(_, line)| *line)
			};
			let known = PaymentDefaults {
				from: Some(last.parent.account.clone()),
				principal_category: match &last.principal.category {
					Some(_) => offered(&last.principal.category),
					None => from_terms.principal_category.clone(),
				},
				..PaymentDefaults::default()
			};
			let expense_lines = children(data, &last.parent.id)
				.into_iter()
				.filter(|line| line.id != last.principal.id && line.transfer.is_none())
				.filter(|line| !is_anothers(data, line, loan))
				.any(|line| kind_of(data, line) == Some(CategoryKind::Expense));
			if !expense_lines {
				PaymentDefaults {
					total: Some(last.principal.amount.checked_neg()?),
					escrow: Some(Money::ZERO),
					..known
				}
			} else if parts.is_empty() {
				PaymentDefaults {
					total: from_terms.total,
					escrow: from_terms.escrow,
					..known
				}
			} else {
				let principal = last.principal.amount.checked_neg()?;
				let interest = line(LoanPart::Interest)
					.map(|line| line.amount.checked_neg())
					.transpose()?;
				let escrow = match line(LoanPart::Escrow) {
					Some(line) => line.amount.checked_neg()?,
					None => Money::ZERO,
				};
				PaymentDefaults {
					total: Some(
						principal
							.checked_add(interest.unwrap_or(Money::ZERO))?
							.checked_add(escrow)?,
					),
					interest,
					escrow: Some(escrow),
					interest_category: line(LoanPart::Interest).and_then(|l| offered(&l.category)),
					escrow_category: line(LoanPart::Escrow).and_then(|l| offered(&l.category)),
					..known
				}
			}
		}
		None => from_terms,
	};
	if let Some(due) = prefill(linked, loan, today, None, today)? {
		let escrow = defaults.escrow.unwrap_or(Money::ZERO);
		let room = defaults.total.map(|total| total.checked_sub(escrow));
		defaults.interest = due.interest(room.transpose()?.unwrap_or(Money::ZERO));
	}
	if let Some(total) = defaults.total {
		let principal = total
			.checked_sub(defaults.interest.unwrap_or(Money::ZERO))?
			.checked_sub(defaults.escrow.unwrap_or(Money::ZERO))?;
		if principal > owed {
			defaults.total = Some(total.checked_sub(principal.checked_sub(owed)?)?);
		}
	}
	Ok(defaults)
}

/// What the wizard saves (DEBT-6). `id` names the payment to replace when it
/// is a live split; otherwise it is the new payment's id. A part's category
/// is needed only when the part isn't 0. `fund_principal` also budgets the
/// principal from To Budget into its envelope (A.6, `principal_funding`);
/// it is refused when the draft replaces a payment.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaymentDraft {
	pub id: Option<TransactionId>,
	pub from: AccountId,
	pub loan: AccountId,
	pub date: CivilDate,
	pub parts: Parts,
	pub principal_category: CategoryId,
	pub interest_category: Option<CategoryId>,
	pub escrow_category: Option<CategoryId>,
	pub fees_category: Option<CategoryId>,
	pub notes: Option<String>,
	pub cleared: bool,
	pub fund_principal: bool,
	/// Which of the loan's own transactions it is, when the preview asks.
	pub sides: Sides,
}

/// What a gift or transit card's envelope gives a payment's principal, or
/// already holds for it (GC-2).
fn card_gives(
	data: &BudgetData,
	rows: &[Row],
	payment: &TransactionId,
	today: CivilDate,
) -> Result<Money, CoreError> {
	let given = crate::wallet::given_to_principal(data, rows, today)?;
	let with_payment = crate::writes::applied(data, rows);
	let category = principal_envelope(&with_payment, payment);
	Ok(category
		.and_then(|category| given.get(&category).copied())
		.unwrap_or(Money::ZERO))
}

fn principal_envelope(data: &BudgetData, payment: &TransactionId) -> Option<CategoryId> {
	children(data, payment)
		.into_iter()
		.find(|line| line.transfer.is_some())
		.and_then(|line| line.category.as_ref())
		.and_then(|category| data.resolve_category(category).cloned())
}

/// The loan's own transactions a new payment could be the other side of.
fn other_sides(data: &BudgetData, draft: &PaymentDraft) -> Result<Joins, CoreError> {
	if replaces(data, draft).is_some() {
		return Ok(Joins::default());
	}
	Ok(veritas_rules::join_loan(
		data,
		&draft.loan,
		draft.date,
		draft.parts.principal()?,
		&draft.sides,
	))
}

/// The payment the draft replaces, split already or one whole transfer.
fn replaces<'a>(data: &BudgetData, draft: &'a PaymentDraft) -> Option<&'a TransactionId> {
	let into_loan = |row: &Transaction| {
		row.split == SplitRole::None
			&& transactions::transfer_account(data, row.payee.as_ref()).as_ref()
				== Some(&draft.loan)
	};
	draft.id.as_ref().filter(|id| {
		data.transactions.get(*id).is_some_and(|row| {
			alive(data, row) && (row.split == SplitRole::Parent || into_loan(row))
		})
	})
}

fn category_of_kind(
	data: &BudgetData,
	category: &CategoryId,
	kind: CategoryKind,
	what: &str,
) -> Result<(), CoreError> {
	data.categories
		.get(category)
		.filter(|c| !c.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "category",
			id: category.to_string(),
		})?;
	if data.category_kind(category) != kind {
		let wanted = match kind {
			CategoryKind::DebtPrincipal => "a debt paydown envelope",
			_ => "a spending envelope",
		};
		return Err(CoreError::Invalid(format!("Put the {what} in {wanted}.")));
	}
	Ok(())
}

/// The DEBT-2.2 shortfall as copy shows it: when whole units are shown, a
/// part of a unit rounds up, so the message never names less than is
/// missing (5050 short reads "$51", never "$50").
fn shortfall_shown(short_by: Money, data: &BudgetData) -> Result<Money, CoreError> {
	if !(data.format.hide_fraction || data.format.decimal_places() == 0) {
		return Ok(short_by);
	}
	let whole = short_by
		.minor()
		.checked_add(99)
		.ok_or(CoreError::Overflow)?
		/ 100;
	whole
		.checked_mul(100)
		.map(Money::from_minor)
		.ok_or(CoreError::Overflow)
}

/// DEBT-6's rows: a split from `from` whose payee is the lender, a principal
/// line that transfers to the loan, and expense lines for interest, escrow
/// and fees (parts of 0 get no line). A payment smaller than its other parts
/// is refused (DEBT-2.2). Replacing a payment replaces its lines and their
/// counterparts in the same step (A.2).
pub fn record_payment(
	data: &BudgetData,
	draft: &PaymentDraft,
	book: &RuleBook,
	today: CivilDate,
	now_ms: f64,
) -> Result<(Vec<Row>, TransactionId), CoreError> {
	if draft.fund_principal && replaces(data, draft).is_some() {
		return Err(CoreError::Invalid(
			"The principal can be budgeted only when you record a payment, so move the budget by hand for this one.".to_owned(),
		));
	}
	let (mut rows, id) = written(data, draft, book, today, now_ms)?;
	if draft.fund_principal {
		let given = card_gives(data, &rows, &id, today)?;
		let principal = draft.parts.principal()?.checked_sub(given)?;
		let with_payment = crate::writes::applied(data, &rows);
		rows.extend(fund_principal(&with_payment, &id, draft.date, principal)?);
	}
	Ok((rows, id))
}

fn written(
	data: &BudgetData,
	draft: &PaymentDraft,
	book: &RuleBook,
	today: CivilDate,
	now_ms: f64,
) -> Result<(Vec<Row>, TransactionId), CoreError> {
	let principal = draft.parts.principal()?;
	if principal.is_negative() {
		let short = currency_text(
			shortfall_shown(principal.checked_neg()?, data)?,
			&data.format,
		);
		// A tracked loan's next payment asks for what this one leaves.
		let instead = if data.tracked_interest(&draft.loan).is_some() {
			" Lower the interest to fit, and the rest carries over to the next payment."
		} else {
			" Record unpaid interest as an adjustment on the loan instead."
		};
		return Err(CoreError::Invalid(format!(
			"This payment is {short} less than its interest, escrow and fees.{instead}"
		)));
	}
	if draft.parts.total == Money::ZERO {
		return Err(CoreError::Invalid("Enter the payment total.".to_owned()));
	}
	let from = live_account(data, &draft.from)?;
	if from.off_budget {
		return Err(CoreError::Invalid(
			"Pay the loan from an on-budget account.".to_owned(),
		));
	}
	loan_account(data, &draft.loan, draft.date)?;
	let mut lines = Vec::new();
	let mut line = |amount: Money, category: &CategoryId, payee| -> Result<(), CoreError> {
		if amount != Money::ZERO {
			lines.push(Line {
				id: None,
				amount: amount.checked_neg()?,
				payee,
				category: Some(category.clone()),
				notes: None,
			});
		}
		Ok(())
	};
	if principal != Money::ZERO {
		category_of_kind(
			data,
			&draft.principal_category,
			CategoryKind::DebtPrincipal,
			"principal",
		)?;
		let to_loan = transfer_payee(data, &draft.loan).ok_or_else(|| CoreError::NotFound {
			entity: "transfer payee",
			id: draft.loan.to_string(),
		})?;
		line(principal, &draft.principal_category, Some(to_loan))?;
	}
	let mut written_parts = Vec::new();
	for (amount, category, what, part) in [
		(
			draft.parts.interest,
			&draft.interest_category,
			"interest",
			LoanPart::Interest,
		),
		(
			draft.parts.escrow,
			&draft.escrow_category,
			"escrow",
			LoanPart::Escrow,
		),
		(
			draft.parts.fees,
			&draft.fees_category,
			"fees",
			LoanPart::Fees,
		),
	] {
		if amount == Money::ZERO {
			continue;
		}
		written_parts.push(part);
		let category = category
			.as_ref()
			.ok_or_else(|| CoreError::Invalid(format!("Choose an envelope for the {what}.")))?;
		category_of_kind(data, category, CategoryKind::Expense, what)?;
		line(amount, category, None)?;
	}
	let mut rows = Vec::new();
	let lender = data
		.account_meta
		.get(&draft.loan)
		.and_then(|meta| meta.lender.clone());
	let payee = match lender {
		Some(name) => {
			let (payee_rows, payee) = payee_named(data, &name)?;
			rows.extend(payee_rows);
			Some(payee)
		}
		None => None,
	};
	let with_payee = crate::writes::applied(data, &rows);
	let replacing = replaces(data, draft).cloned();
	let split = Draft {
		id: if replacing.is_some() {
			None
		} else {
			draft.id.clone()
		},
		account: draft.from.clone(),
		date: draft.date,
		amount: draft.parts.total.checked_neg()?,
		payee,
		category: None,
		notes: draft.notes.clone().filter(|notes| !notes.trim().is_empty()),
		cleared: draft.cleared,
		splits: lines,
	};
	let id = match replacing {
		Some(id) => {
			rows.extend(transactions::edit(
				&with_payee,
				&id,
				&split,
				Some(book),
				now_ms,
			)?);
			id
		}
		None => {
			let joins =
				veritas_rules::join_loan(data, &draft.loan, draft.date, principal, &draft.sides);
			joins.check(data)?;
			let Planned {
				rows: mut written,
				id,
				..
			} = transactions::insert(&with_payee, &split, Some(book), now_ms)?;
			join_rows(data, &mut written, &joins);
			rows.extend(written);
			id
		}
	};
	let with_lines = crate::writes::applied(data, &rows);
	let estimate = interest_due(data, draft, today)?.and_then(|due| due.interest);
	let estimate = estimate.filter(|interest| *interest == draft.parts.interest);
	rows.extend(part_rows(
		&with_lines,
		&id,
		&draft.loan,
		&written_parts,
		estimate,
	)?);
	Ok((rows, id))
}

/// D76: records which expense line of `payment` is which part. The lines
/// were just written in the order principal, interest, escrow, fees, so
/// the expense children in Actual's split order are `parts` in order. Any
/// earlier rows for the payment (an edit) are tombstoned first.
fn part_rows(
	data: &BudgetData,
	payment: &TransactionId,
	loan: &AccountId,
	parts: &[LoanPart],
	interest: Option<Money>,
) -> Result<Vec<Row>, CoreError> {
	let mut rows: Vec<Row> = data
		.loan_payment_parts
		.values()
		.filter(|row| !row.tombstone && &row.payment == payment)
		.map(|row| {
			Row::LoanPaymentPart(LoanPaymentPart {
				tombstone: true,
				..row.clone()
			})
		})
		.collect();
	let lines: Vec<&Transaction> = children(data, payment)
		.into_iter()
		.filter(|line| line.transfer.is_none())
		.collect();
	if lines.len() != parts.len() {
		return Err(CoreError::Internal(format!(
			"the payment has {} expense lines but {} parts were written",
			lines.len(),
			parts.len()
		)));
	}
	rows.extend(lines.into_iter().zip(parts).map(|(line, part)| {
		Row::LoanPaymentPart(LoanPaymentPart {
			id: LoanPaymentPartId::new(veritas_actual::new_id()),
			payment: payment.clone(),
			line: line.id.clone(),
			part: *part,
			loan: Some(loan.clone()),
			computed: interest.filter(|_| *part == LoanPart::Interest),
			tombstone: false,
		})
	}));
	Ok(rows)
}

/// Points a payment's principal at the transaction the loan's own file brought
/// in, in place of the one `rows` would add (LN-5.8). The bank's own details
/// stay on it.
pub(crate) fn join_rows(data: &BudgetData, rows: &mut Vec<Row>, joins: &Joins) {
	for (loan, id) in &joins.rows {
		let Some(own) = data.transactions.get(id) else {
			continue;
		};
		let added = rows.iter().position(|row| {
			matches!(row, Row::Transaction(row)
				if row.account == *loan && row.amount == own.amount && row.transfer.is_some())
		});
		let Some(Row::Transaction(added)) = added.map(|at| rows.remove(at)) else {
			continue;
		};
		for row in rows.iter_mut() {
			if let Row::Transaction(row) = row
				&& added.transfer.as_ref() == Some(&row.id)
			{
				row.transfer = Some(id.clone());
			}
		}
		rows.push(Row::Transaction(Transaction {
			payee: added.payee,
			transfer: added.transfer,
			..own.clone()
		}));
	}
}

/// The records that say which line of a bill's payment is which part of which
/// loan (D76, LN-3).
pub(crate) fn posted_parts(posted: &Planned, lines: &[PaidLine]) -> Vec<Row> {
	let children = posted.rows.iter().filter_map(|row| match row {
		Row::Transaction(row) => match &row.split {
			SplitRole::Child { parent } if *parent == posted.id => Some(&row.id),
			_ => None,
		},
		_ => None,
	});
	children
		.zip(lines)
		.filter_map(|(id, line)| {
			let (loan, part) = line.loan.as_ref().zip(line.part)?;
			Some(Row::LoanPaymentPart(LoanPaymentPart {
				id: LoanPaymentPartId::new(veritas_actual::new_id()),
				payment: posted.id.clone(),
				line: id.clone(),
				part,
				loan: Some(loan.clone()),
				computed: line
					.estimate
					.then(|| line.amount.checked_abs().ok())
					.flatten(),
				tombstone: false,
			}))
		})
		.collect()
}

/// LN-2: whether the bill has payments other than those into `loan` that never
/// reached any loan, so they stay spending when it is pointed at this one.
pub fn paid_outside(
	data: &BudgetData,
	bill: &ScheduleId,
	loan: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let linked = LinkedRows::new(data);
	let to_a_loan = |row: &Transaction| {
		let other = row.transfer.as_ref();
		let Some(other) = other.and_then(|other| data.transactions.get(other)) else {
			return Ok(false);
		};
		Ok::<_, CoreError>(
			&other.account == loan
				|| veritas_rules::is_loan(data, &linked, &other.account, today)?
				|| veritas_rules::is_loan(data, &linked, &other.account, row.date)?,
		)
	};
	let payments = data
		.transactions
		.values()
		.filter(|row| alive(data, row) && !matches!(row.split, SplitRole::Child { .. }))
		.filter(|row| &row.account != loan)
		.filter(|row| veritas_rules::owner(data, row) == Some(bill));
	for row in payments {
		let mut reached = to_a_loan(row)?;
		for line in children(data, &row.id) {
			reached = reached || to_a_loan(line)?;
		}
		if !reached {
			return Ok(true);
		}
	}
	Ok(false)
}

fn part_name(part: LoanPart) -> &'static str {
	match part {
		LoanPart::Interest => "interest",
		LoanPart::Escrow => "escrow",
		LoanPart::Fees => "fees",
	}
}

fn is_principal(line: &&PaidLine) -> bool {
	line.loan.is_some() && line.part.is_none()
}

const PARTS_GO_ONE_WAY: &str = "Enter each part of the payment as a positive amount.";
const PARTS_OVER_PAYMENT: &str =
	"The parts come to more than the payment, so lower one of them or raise the amount.";

/// DEBT-6's rules for the lines of a bill's payment: they add up to it, and
/// each part of a loan has an envelope of its kind.
pub fn check_lines(data: &BudgetData, total: Money, lines: &[PaidLine]) -> Result<(), CoreError> {
	if lines.is_empty() {
		return Ok(());
	}
	let sum = Money::checked_sum(lines.iter().map(|line| line.amount))?;
	if sum != total {
		return Err(CoreError::Invalid(format!(
			"The split lines add up to {}, not {}. Make them match before saving.",
			currency_text(sum, &data.format),
			currency_text(total, &data.format),
		)));
	}
	let forward = |line: &PaidLine| line.amount.minor().signum() == total.minor().signum();
	for line in lines {
		storable(line.amount)?;
		let Some(part) = line.part else {
			continue;
		};
		if !forward(line) {
			return Err(CoreError::Invalid(PARTS_GO_ONE_WAY.to_owned()));
		}
		let what = part_name(part);
		let category = line
			.category
			.as_ref()
			.ok_or_else(|| CoreError::Invalid(format!("Choose an envelope for the {what}.")))?;
		category_of_kind(data, category, CategoryKind::Expense, what)?;
	}
	for line in lines.iter().filter(is_principal) {
		if !forward(line) {
			return Err(CoreError::Invalid(PARTS_OVER_PAYMENT.to_owned()));
		}
		check_principal(data, line.category.as_ref())?;
	}
	Ok(())
}

pub(crate) fn check_principal(
	data: &BudgetData,
	category: Option<&CategoryId>,
) -> Result<(), CoreError> {
	let category = category.ok_or_else(|| {
		CoreError::Invalid("Choose a debt paydown envelope for the principal.".to_owned())
	})?;
	category_of_kind(data, category, CategoryKind::DebtPrincipal, "principal")
}

/// What one envelope would get for the principal a payment files in it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Funding {
	pub category: CategoryId,
	pub asked: Money,
	/// What To Budget can give it, 0 included.
	pub budgeted: Money,
}

/// DEBT-6 A.6 for every principal line of a bill's payment, in order, with the
/// rows that budget it. `set_aside` is what a gift or transit card's envelope
/// already gives each one (GC-2).
pub(crate) fn fund_lines(
	data: &BudgetData,
	date: CivilDate,
	lines: &[PaidLine],
	set_aside: &BTreeMap<CategoryId, Money>,
) -> Result<(Vec<Funding>, Vec<Row>), CoreError> {
	let mut asked: Vec<(CategoryId, Money)> = Vec::new();
	for line in lines.iter().filter(is_principal) {
		let Some(category) = line
			.category
			.as_ref()
			.and_then(|category| data.resolve_category(category))
		else {
			continue;
		};
		let amount = principal_funding_asked(line.amount.checked_neg()?);
		match asked.iter_mut().find(|(of, _)| of == category) {
			Some((_, sum)) => *sum = sum.checked_add(amount)?,
			None => asked.push((category.clone(), amount)),
		}
	}
	let mut rows = Vec::new();
	let mut funding = Vec::new();
	for (category, asked) in asked {
		let given = set_aside.get(&category).copied().unwrap_or(Money::ZERO);
		let asked = principal_funding_asked(asked.checked_sub(given)?);
		if asked == Money::ZERO {
			continue;
		}
		let budgeted_so_far;
		let data = if rows.is_empty() {
			data
		} else {
			budgeted_so_far = crate::writes::applied(data, &rows);
			&budgeted_so_far
		};
		let budgeted = principal_funding(data, date, asked)?;
		if budgeted != Money::ZERO {
			rows.extend(budget_more(data, date, budgeted, &category)?);
		}
		funding.push(Funding {
			category,
			asked,
			budgeted,
		});
	}
	Ok((funding, rows))
}

fn budget_more(
	data: &BudgetData,
	date: CivilDate,
	amount: Money,
	category: &CategoryId,
) -> Result<Vec<Row>, CoreError> {
	let sheet = EnvelopeSheet::compute(data, date)?;
	let editor = BudgetEditor::new(data, &sheet);
	let writes = editor.transfer_available(date.year_month(), amount, category)?;
	Ok(crate::writes::rows(data, &writes))
}

/// DEBT-6 A.6: what funding `principal` budgets from To Budget in the
/// month of `date`, as Actual's `transferAvailable` moves it
/// (`budget/actions.ts:578-593`): the principal exactly (D83), clamped to
/// `max(0, min(amount, to_budget))`.
pub fn principal_funding(
	data: &BudgetData,
	date: CivilDate,
	principal: Money,
) -> Result<Money, CoreError> {
	let amount = principal_funding_asked(principal);
	if amount == Money::ZERO {
		return Ok(Money::ZERO);
	}
	let sheet = EnvelopeSheet::compute(data, date)?;
	let to_budget = sheet
		.summary(date.year_month())
		.map_or(Money::ZERO, |month| month.to_budget);
	Ok(amount.min(to_budget).max(Money::ZERO))
}

/// The principal before the clamp, exactly, in every currency (CLS-12.18
/// rule 5). 0 when there is no principal.
pub fn principal_funding_asked(principal: Money) -> Money {
	principal.max(Money::ZERO)
}

/// Budgets the envelope of the principal line actually written, through
/// its category mapping, with `transferAvailable`, which writes no movement
/// note. Nothing is written when the amount comes to 0.
fn fund_principal(
	data: &BudgetData,
	payment: &TransactionId,
	date: CivilDate,
	principal: Money,
) -> Result<Vec<Row>, CoreError> {
	let Some(category) = principal_envelope(data, payment) else {
		return Ok(Vec::new());
	};
	let amount = principal_funding(data, date, principal)?;
	if amount == Money::ZERO {
		return Ok(Vec::new());
	}
	budget_more(data, date, amount, &category)
}

#[cfg(test)]
mod tests {
	use super::*;
	use veritas_domain::SmallestUnit;

	/// DEBT-5 L-2 and L-3: the estimate rounds half up and is exact when it can be.
	#[test]
	fn the_interest_hint_rounds_half_up() {
		let estimate = |owed, rate: i64| {
			month_interest(Money::from_minor(owed), rate * 10_000, SmallestUnit::CENT).unwrap()
		};
		assert_eq!(estimate(980_000, 980), Money::from_minor(8_003));
		assert_eq!(estimate(948_000, 980), Money::from_minor(7_742));
		assert_eq!(estimate(60_000, 1), Money::from_minor(1), "0.5 rounds up");
		assert_eq!(estimate(59_999, 1), Money::ZERO);
		assert_eq!(estimate(0, 980), Money::ZERO);
	}

	/// DEBT-2.2: with whole units shown, the named shortfall rounds up, so
	/// it is never less than what is missing.
	#[test]
	fn a_shortfall_shown_in_whole_units_rounds_up() {
		let mut data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		let shown = |data: &BudgetData, minor| {
			shortfall_shown(Money::from_minor(minor), data)
				.unwrap()
				.minor()
		};
		assert_eq!(shown(&data, 5_050), 5_050, "cents shown: exact");
		data.format.hide_fraction = true;
		assert_eq!(shown(&data, 5_050), 5_100);
		assert_eq!(shown(&data, 5_001), 5_100);
		assert_eq!(shown(&data, 5_000), 5_000);
		data.format.hide_fraction = false;
		data.format.currency_code = Some("JPY".to_owned());
		assert_eq!(shown(&data, 2_001), 2_100, "0 places: 21 yen, not 20");
	}

	/// CLS-12.24: a 2-place budget that hides decimals rounds the shortfall up as well.
	#[test]
	fn a_shortfall_in_a_dollar_budget_with_decimals_hidden_reads_in_whole_dollars() {
		let mut data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		data.format.currency_code = Some("USD".to_owned());
		let text = |data: &BudgetData, minor| {
			currency_text(
				shortfall_shown(Money::from_minor(minor), data).unwrap(),
				&data.format,
			)
		};
		assert_eq!(text(&data, 2_001), "$20.01");
		assert_eq!(text(&data, 1), "$0.01");
		data.format.hide_fraction = true;
		data.format.hide_fraction_pref = Some("true".to_owned());
		assert_eq!(text(&data, 2_001), "$21");
		assert_eq!(text(&data, 2_000), "$20");
		assert_eq!(text(&data, 1), "$1", "never $0 for a payment that is short");
	}

	/// DEBT-2.1 and DEBT-5 L-1, L-4, L-5, L-9.
	#[test]
	fn principal_is_what_the_other_parts_leave() {
		let parts = |total, interest, escrow, fees| Parts {
			total: Money::from_minor(total),
			interest: Money::from_minor(interest),
			escrow: Money::from_minor(escrow),
			fees: Money::from_minor(fees),
		};
		let principal = |p: Parts| p.principal().unwrap().minor();
		assert_eq!(principal(parts(40_000, 8_000, 0, 0)), 32_000);
		assert_eq!(principal(parts(200_000, 100_000, 40_000, 0)), 60_000);
		assert_eq!(principal(parts(42_500, 8_000, 0, 2_500)), 32_000);
		assert_eq!(principal(parts(5_000, 8_000, 0, 0)), -3_000);
		assert!(parts(40_000, -1, 0, 0).principal().is_err());
	}
}
