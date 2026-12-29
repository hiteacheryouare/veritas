//! Paying a bill in part, in lines and into a loan (docs/finance/loans.md
//! LN-3, LN-5, LN-16), and where money coming into the budget is from (LN-17).

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, LoanPart, Money, PayeeId, ScheduleId,
	TransactionId,
};
use veritas_rules::{
	AmountRange, BillLine as CoreBillLine, LinkedRows, PaidLine, PayRequest, Rest, RuleBook, Wait,
};
use veritas_session::bill_offers::{BillOffer, TowardBill as CoreToward};
use veritas_session::payment_lines::{self, LineChange, ShownLines};
use veritas_session::transactions::transfer_account;
use veritas_session::transfers::{
	Filed, TransferPurpose as CorePurpose, TransferQuestion as Asked,
};
use veritas_session::{bills, make_transfer, transfers};

use crate::FfiError;
use crate::bills_page::BillFigure;
use crate::budget::{civil_date, money};
use crate::money::{
	LoanInterestTwice, LoanSide, LoanSideChoice, LoanSideQuestion, side_questions, sides,
};
use crate::session::Session;

/// v86, LN-5.1: what becomes of a date a payment leaves short.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillRest {
	StillDue,
	/// Nothing more is due on it.
	ThatsAll,
}

impl From<Rest> for BillRest {
	fn from(rest: Rest) -> Self {
		match rest {
			Rest::StillDue => BillRest::StillDue,
			Rest::ThatsAll => BillRest::ThatsAll,
		}
	}
}

impl From<BillRest> for Rest {
	fn from(rest: BillRest) -> Self {
		match rest {
			BillRest::StillDue => Rest::StillDue,
			BillRest::ThatsAll => Rest::ThatsAll,
		}
	}
}

/// v86, D76. Which part of a loan's payment a line is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum LoanPaymentPart {
	Interest,
	Escrow,
	Fees,
}

/// v86, LN-3 and LN-16. Why a bill isn't posted until the person looks at it.
/// None of these is an error.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BillWait {
	/// Every loan it pays owes nothing. The bill can end.
	PaidOff,
	/// The amount is less than its lines with a fixed amount.
	Lines,
	/// No earlier payment says what part is interest or escrow, or which
	/// envelope it takes.
	FirstPayment,
	/// The principal has no debt paydown envelope.
	Envelope,
	/// A loan with escrow, and an amount its last payment, `last`, doesn't
	/// explain. A magnitude.
	Amount { last: i64 },
	/// More than one transaction in the loan's account could be this payment.
	OtherSide,
	/// v87. A payment on `date` already has interest, which may be for the
	/// same days.
	LaterPayment { date: String },
}

impl From<Wait> for BillWait {
	fn from(wait: Wait) -> Self {
		match wait {
			Wait::PaidOff => BillWait::PaidOff,
			Wait::Lines => BillWait::Lines,
			Wait::FirstPayment => BillWait::FirstPayment,
			Wait::Envelope => BillWait::Envelope,
			Wait::Amount { last, .. } => BillWait::Amount { last: last.minor() },
			Wait::OtherSide => BillWait::OtherSide,
			Wait::LaterPayment(date) => BillWait::LaterPayment {
				date: date.to_string(),
			},
		}
	}
}

/// v86. One line of a payment, signed as the payment is.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillPaymentLine {
	pub amount: i64,
	pub payee_id: Option<String>,
	/// `nil` when the person has to choose one.
	pub category_id: Option<String>,
	pub notes: Option<String>,
	/// The loan it pays, and `part`, which is `nil` for the principal.
	pub loan_account_id: Option<String>,
	pub part: Option<LoanPaymentPart>,
	/// v87. It is the interest we worked out, so "about" goes before it. A
	/// line `changeBillLine` changed is the person's own.
	#[uniffi(default = false)]
	pub is_estimate: bool,
}

impl From<&PaidLine> for BillPaymentLine {
	fn from(line: &PaidLine) -> Self {
		BillPaymentLine {
			amount: line.amount.minor(),
			payee_id: line.payee.as_ref().map(ToString::to_string),
			category_id: line.category.as_ref().map(ToString::to_string),
			notes: line.notes.clone(),
			loan_account_id: line.loan.as_ref().map(ToString::to_string),
			part: line.part.map(|part| match part {
				LoanPart::Interest => LoanPaymentPart::Interest,
				LoanPart::Escrow => LoanPaymentPart::Escrow,
				LoanPart::Fees => LoanPaymentPart::Fees,
			}),
			is_estimate: line.estimate,
		}
	}
}

impl From<&BillPaymentLine> for PaidLine {
	fn from(line: &BillPaymentLine) -> Self {
		PaidLine {
			amount: money(line.amount),
			payee: line.payee_id.as_deref().map(PayeeId::new),
			category: line.category_id.as_deref().map(CategoryId::new),
			notes: line.notes.clone(),
			loan: line.loan_account_id.as_deref().map(AccountId::new),
			part: line.part.map(|part| match part {
				LoanPaymentPart::Interest => LoanPart::Interest,
				LoanPaymentPart::Escrow => LoanPart::Escrow,
				LoanPaymentPart::Fees => LoanPart::Fees,
			}),
			estimate: line.is_estimate,
		}
	}
}

/// v86. What Mark Paid sends (R-BILL-3, LN-5.4).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillPayment {
	pub bill_id: String,
	/// `BillCard.date`. When it is no longer the bill's first unpaid date,
	/// nothing is written and the answer is `Invalid`.
	pub occurrence: String,
	/// `BillCard.dateLeft`: `Invalid` when the date needs another amount by
	/// now, so a second click never pays the rest as well.
	pub showed: Option<BillFigure>,
	/// Signed as the bill's own amount is.
	pub amount: i64,
	pub date: String,
	pub rest: BillRest,
	/// The preview's lines as the person left them. `nil` divides `amount`
	/// as the preview does. Lines at 0 aren't written.
	#[uniffi(default = None)]
	pub lines: Option<Vec<BillPaymentLine>>,
	/// The answers to `BillPaymentPreview.asks`.
	#[uniffi(default = [])]
	pub sides: Vec<LoanSide>,
	/// DEBT-6 A.6: also budgets the loan principal, as `funding` says.
	#[uniffi(default = false)]
	pub budget_principal: bool,
}

impl BillPayment {
	pub(crate) fn id(&self) -> ScheduleId {
		ScheduleId::new(self.bill_id.as_str())
	}

	pub(crate) fn request(&self) -> Result<PayRequest, CoreError> {
		let lines = self.lines.as_ref().map(|lines| {
			let lines = lines.iter().filter(|line| line.amount != 0);
			lines.map(PaidLine::from).collect()
		});
		Ok(PayRequest {
			occurrence: civil_date(&self.occurrence)?,
			showed: self.showed.map(range),
			amount: money(self.amount),
			date: civil_date(&self.date)?,
			rest: self.rest.into(),
			lines,
			sides: sides(&self.sides),
		})
	}
}

pub(crate) fn range(shown: BillFigure) -> AmountRange {
	AmountRange {
		low: money(shown.low),
		high: money(shown.high),
		about: shown.about,
	}
}

/// v86. One date a payment pays, with what it gets, a magnitude.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillPaidDate {
	pub date: String,
	pub amount: i64,
}

/// v86, DEBT-6 A.6. What `budgetPrincipal` would budget in one envelope.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PrincipalFunding {
	pub category_id: String,
	pub category_name: String,
	/// The principal, less what a gift or transit card's envelope gives it.
	pub asked: i64,
	/// What To Budget can give, 0 included.
	pub budgeted: i64,
}

/// v86. What Mark Paid would do. Writes nothing.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillPaymentPreview {
	/// Oldest first. More than one when the amount covers more.
	pub pays: Vec<BillPaidDate>,
	/// What the one date it leaves short still needs. `nil` when none is
	/// short, so there is nothing to ask.
	pub short: Option<i64>,
	/// Empty for a payment that is one plain transaction. Lines at 0 are
	/// here too, for their fields.
	pub lines: Vec<BillPaymentLine>,
	/// The line that takes what the others leave, by its place in `lines`.
	pub rest_line: Option<u32>,
	pub funding: Vec<PrincipalFunding>,
	/// One for each loan with more than one transaction this could be,
	/// answered or not.
	pub asks: Vec<LoanSideQuestion>,
	/// Why it can't be saved with these lines yet.
	pub problem: Option<String>,
	/// v88. One for each loan whose interest was already counted when it was
	/// added (INT-4.1e). Ask before saving.
	#[uniffi(default = [])]
	pub counted_twice: Vec<BillInterestTwice>,
	/// v88. `lines` with only the interest that is new, and the rest under
	/// principal. `nil` when none was counted twice.
	#[uniffi(default = None)]
	pub lines_without: Option<Vec<BillPaymentLine>>,
	/// v88. The loans with interest typed for a day we add it. v89: their ids,
	/// where it was their names.
	#[uniffi(default = [])]
	pub already_adding: Vec<String>,
}

/// v88. A payment's interest on one loan.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillInterestTwice {
	pub loan_account_id: String,
	pub loan_name: String,
	/// All of it, over every line.
	pub interest: i64,
	pub twice: LoanInterestTwice,
}

/// v86. A figure typed in one of a payment's fields, a magnitude.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BillLineChange {
	Line {
		at: u32,
		amount: i64,
	},
	/// All of what goes to one loan.
	Share {
		loan_account_id: String,
		amount: i64,
	},
}

/// v86. The payment's lines after one figure was typed. A loan's principal
/// takes what its interest and escrow leave of its share, and `rest_line`
/// takes what every line leaves of `total`, which is signed as the payment is.
#[uniffi::export]
pub fn change_bill_line(
	lines: Vec<BillPaymentLine>,
	rest_line: Option<u32>,
	total: i64,
	change: BillLineChange,
) -> Result<Vec<BillPaymentLine>, FfiError> {
	crate::guard(|| {
		let shown = ShownLines {
			lines: lines.iter().map(PaidLine::from).collect(),
			rest: rest_line.map(|at| at as usize),
		};
		let change = match change {
			BillLineChange::Line { at, amount } => LineChange::Line {
				at: at as usize,
				amount: money(amount),
			},
			BillLineChange::Share {
				loan_account_id,
				amount,
			} => LineChange::Share {
				loan: AccountId::new(loan_account_id),
				amount: money(amount),
			},
		};
		let lines = payment_lines::with_change(&shown, money(total), &change)?;
		Ok(lines.iter().map(BillPaymentLine::from).collect())
	})
}

/// v86, LN-16. One line of a bill, as its editor saves it. `amount` is a
/// magnitude, and `nil` takes what the other lines leave: exactly one does.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillLine {
	pub amount: Option<i64>,
	/// `nil` is the bill's own payee.
	pub payee_id: Option<String>,
	pub category_id: Option<String>,
	pub notes: Option<String>,
}

impl From<&CoreBillLine> for BillLine {
	fn from(line: &CoreBillLine) -> Self {
		BillLine {
			amount: line.amount.map(Money::minor),
			payee_id: line.payee.as_ref().map(ToString::to_string),
			category_id: line.category.as_ref().map(ToString::to_string),
			notes: line.notes.clone(),
		}
	}
}

impl From<&BillLine> for CoreBillLine {
	fn from(line: &BillLine) -> Self {
		CoreBillLine {
			amount: line.amount.map(money),
			payee: line.payee_id.as_deref().map(PayeeId::new),
			category: line.category_id.as_deref().map(CategoryId::new),
			notes: line.notes.clone(),
		}
	}
}

/// v86, LN-2. A bill whose payee is a loan pays it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillLoan {
	pub account_id: String,
	pub name: String,
	/// The bill has payments that never reached the loan. They stay spending.
	pub has_payments_outside: bool,
}

/// v86, LN-5.8. A bill's date a row in a file could pay. Nothing is paid
/// unless the choice has `toward`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportBillOffer {
	pub bill_id: String,
	pub name: Option<String>,
	pub date: String,
	/// What the date needs before the row, and after it, magnitudes. `short`
	/// is `nil` when the row pays all of it.
	pub left: i64,
	pub short: Option<i64>,
	/// The answer the review starts on when `short` isn't `nil`.
	pub rest: BillRest,
	pub asks: Vec<LoanSideQuestion>,
}

/// v86. The offer the person took.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TowardBill {
	pub bill_id: String,
	pub date: String,
	pub rest: BillRest,
	#[uniffi(default = [])]
	pub sides: Vec<LoanSide>,
}

impl TowardBill {
	pub(crate) fn core(&self) -> Result<CoreToward, CoreError> {
		Ok(CoreToward {
			bill: ScheduleId::new(self.bill_id.as_str()),
			date: civil_date(&self.date)?,
			rest: self.rest.into(),
			sides: sides(&self.sides),
		})
	}
}

/// `side` finds a row that is still in the file.
pub(crate) fn import_offer(
	data: &BudgetData,
	offer: &BillOffer,
	side: impl Fn(&TransactionId) -> Option<LoanSideChoice>,
) -> ImportBillOffer {
	ImportBillOffer {
		bill_id: offer.bill.to_string(),
		name: bill_name(data, &offer.bill),
		date: offer.date.to_string(),
		left: offer.left.minor(),
		short: offer.short.map(Money::minor),
		rest: offer.rest.into(),
		asks: side_questions(data, &offer.asks, side),
	}
}

fn bill_name(data: &BudgetData, id: &ScheduleId) -> Option<String> {
	data.schedule_meta
		.get(id)
		.and_then(|meta| meta.display_name.clone())
		.or_else(|| data.schedules.get(id)?.name.clone())
		.or_else(|| crate::bills::schedule_payee_name(data, id))
}

/// LN-17's answers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MoneyPurpose {
	Debt,
	Savings,
	Other,
}

/// v86, LN-17 and CLS-4.1. One side of a move is outside the budget: what it
/// was for, or, when `incoming`, where the money is from.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TransferQuestion {
	pub outside_account_id: String,
	pub outside_name: String,
	pub incoming: bool,
	/// The answer it opens on, if any, and the envelope that goes with it.
	pub answer: Option<MoneyPurpose>,
	pub category_id: Option<String>,
	/// `false` from a loan: borrowed money isn't income, and an income
	/// envelope is refused.
	pub income_offered: bool,
	/// The income envelope the deposit moves out of, by name.
	pub leaves: Option<String>,
	/// `leaves` is because the money is borrowed, not from a sale.
	pub borrowed: bool,
}

pub(crate) fn question(data: &BudgetData, asked: Asked) -> TransferQuestion {
	let name = |id: &CategoryId| data.categories.get(id).map(|found| found.name.clone());
	TransferQuestion {
		outside_name: data
			.accounts
			.get(&asked.outside)
			.map(|account| account.name.clone())
			.unwrap_or_default(),
		outside_account_id: asked.outside.to_string(),
		incoming: asked.incoming,
		answer: asked.answer.map(|answer| match answer {
			CorePurpose::Debt => MoneyPurpose::Debt,
			CorePurpose::Savings => MoneyPurpose::Savings,
			CorePurpose::Other => MoneyPurpose::Other,
		}),
		category_id: asked.category.as_ref().map(ToString::to_string),
		income_offered: asked.income_offered,
		leaves: asked.leaves.as_ref().and_then(name),
		borrowed: asked.incoming && !asked.income_offered,
	}
}

/// What a card says about the first date of a bill (BL-6 rule 7, LN-5.6).
pub(crate) struct CardFacts {
	pub(crate) wait: Option<BillWait>,
	pub(crate) divides: bool,
	pub(crate) paid_off: Option<CivilDate>,
}

pub(crate) fn card_facts(
	data: &BudgetData,
	book: &RuleBook,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<CardFacts, CoreError> {
	let lines = veritas_rules::paying_lines(data, linked, id, today)?;
	let divides = lines.is_some();
	let wait = if divides {
		veritas_rules::waits_for(book, data, linked, id, today)?
	} else {
		None
	};
	let mut paid_off = None;
	if wait == Some(Wait::PaidOff) {
		for line in lines.iter().flatten() {
			if let Some(loan) = transfer_account(data, line.payee.as_ref()) {
				paid_off = paid_off.max(veritas_session::loans::paid_off_on(data, &loan)?);
			}
		}
	}
	Ok(CardFacts {
		wait: wait.map(Into::into),
		divides,
		paid_off,
	})
}

#[uniffi::export]
impl Session {
	/// v86, LN-5.4. What Mark Paid would do with `payment` as it stands.
	pub fn bill_payment_preview(
		&self,
		payment: BillPayment,
		today: String,
	) -> Result<BillPaymentPreview, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			preview(session.data()?, &payment, today)
		})
	}

	/// v86, LN-2. What choosing `payee_id` as a bill's payee means: the loan
	/// it is, or `nil`. `bill_id` is `nil` for a new bill.
	pub fn bill_loan(
		&self,
		bill_id: Option<String>,
		payee_id: String,
		today: String,
	) -> Result<Option<BillLoan>, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			let data = session.data()?;
			let payee = PayeeId::new(payee_id.as_str());
			let Some(loan) = transfer_account(data, Some(&payee)) else {
				return Ok(None);
			};
			if !veritas_rules::is_loan(data, &LinkedRows::new(data), &loan, today)? {
				return Ok(None);
			}
			let outside = match bill_id {
				Some(id) => {
					let bill = ScheduleId::new(id);
					veritas_session::loans::paid_outside(data, &bill, &loan, today)?
				}
				None => false,
			};
			Ok(Some(BillLoan {
				name: data
					.accounts
					.get(&loan)
					.map(|account| account.name.clone())
					.unwrap_or_default(),
				account_id: loan.to_string(),
				has_payments_outside: outside,
			}))
		})
	}

	/// v86, LN-17. What to ask about a move between two accounts, or `nil`
	/// when both are on the same side of the budget. `category_id` is the
	/// envelope the budget side has now, and `is_transfer` whether it was
	/// already a transfer when it was given it.
	pub fn transfer_question(
		&self,
		from_account_id: String,
		to_account_id: String,
		category_id: Option<String>,
		is_transfer: bool,
	) -> Result<Option<TransferQuestion>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let category = category_id.map(CategoryId::new);
			let asked = transfers::transfer_question(
				data,
				&AccountId::new(from_account_id.as_str()),
				&AccountId::new(to_account_id.as_str()),
				category.as_ref().map(|category| Filed {
					category,
					answered: is_transfer,
				}),
				session.today(),
			)?;
			Ok(asked.map(|asked| question(data, asked)))
		})
	}

	/// v86, LN-17. What to ask before `Command::MakeTransfer` links these two
	/// rows. `nil` when there is nothing to ask.
	pub fn linking_question(
		&self,
		transaction_ids: Vec<String>,
	) -> Result<Option<TransferQuestion>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let ids: Vec<TransactionId> = transaction_ids
				.iter()
				.map(|id| TransactionId::new(id.as_str()))
				.collect();
			let asked = make_transfer::linking_question(data, &ids, session.today())?;
			Ok(asked.map(|asked| question(data, asked)))
		})
	}
}

pub(crate) fn preview(
	data: &BudgetData,
	payment: &BillPayment,
	today: CivilDate,
) -> Result<BillPaymentPreview, CoreError> {
	let id = payment.id();
	let request = payment.request()?;
	let linked = LinkedRows::new(data);
	let found = bills::preview_pay(data, &linked, &id, &request, today)?;
	let typed: Option<Vec<PaidLine>> = payment
		.lines
		.as_ref()
		.filter(|lines| !lines.is_empty())
		.map(|lines| lines.iter().map(PaidLine::from).collect());
	let shown = payment_lines::shown(
		data,
		&linked,
		&id,
		typed.as_ref().unwrap_or(&found.lines),
		today,
	)?;
	let name = |category: &CategoryId| {
		let found = data.categories.get(category);
		found.map(|found| found.name.clone()).unwrap_or_default()
	};
	let loan_name = |loan: &AccountId| {
		let found = data.accounts.get(loan);
		found.map(|found| found.name.clone()).unwrap_or_default()
	};
	let lines_without = (!found.counted_twice.is_empty())
		.then(|| payment_lines::without_counted_twice(&shown, request.amount, &found.counted_twice))
		.transpose()?;
	Ok(BillPaymentPreview {
		lines_without: lines_without.map(|lines| lines.iter().map(Into::into).collect()),
		counted_twice: found
			.counted_twice
			.into_iter()
			.map(|found| BillInterestTwice {
				loan_name: loan_name(&found.loan),
				loan_account_id: found.loan.to_string(),
				interest: found.interest.minor(),
				twice: found.twice.into(),
			})
			.collect(),
		already_adding: found
			.already_adding
			.iter()
			.map(ToString::to_string)
			.collect(),
		pays: found
			.payment
			.dates
			.iter()
			.map(|(date, amount)| BillPaidDate {
				date: date.to_string(),
				amount: amount.minor(),
			})
			.collect(),
		short: found.payment.short.map(Money::minor),
		lines: shown.lines.iter().map(BillPaymentLine::from).collect(),
		rest_line: shown.rest.and_then(|at| u32::try_from(at).ok()),
		funding: found
			.funding
			.iter()
			.map(|funding| PrincipalFunding {
				category_id: funding.category.to_string(),
				category_name: name(&funding.category),
				asked: funding.asked.minor(),
				budgeted: funding.budgeted.minor(),
			})
			.collect(),
		asks: side_questions(data, &[found.asks, found.answered].concat(), |id| {
			crate::money::entered_side(data, id)
		}),
		problem: match veritas_session::loans::check_lines(data, request.amount, &found.lines) {
			Err(CoreError::Invalid(problem)) => Some(problem),
			Err(error) => return Err(error),
			Ok(()) => None,
		},
	})
}
