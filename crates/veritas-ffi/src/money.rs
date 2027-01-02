//! v9: Move money, category kinds, loans and the register's history and tags
//! (R-XFER-1/4, R-DEBT-1/2, CLS-3.3, CLS-4.1, docs/finance/debt.md DEBT-1..6).

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, Row, TransactionId,
};
use veritas_engine::category_kinds::KindTarget as CoreKindTarget;
use veritas_rules::RuleBook;
use veritas_session::{kinds, loans, register, tags, transfers};

use crate::bill_tools::TransferQuestion;
use crate::budget::{civil_date, money};
use crate::session::Session;
use crate::{FfiError, NumberStyle};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CategoryKind {
	Income,
	Expense,
	DebtPrincipal,
	Savings,
}

impl From<veritas_domain::CategoryKind> for CategoryKind {
	fn from(kind: veritas_domain::CategoryKind) -> Self {
		match kind {
			veritas_domain::CategoryKind::Income => CategoryKind::Income,
			veritas_domain::CategoryKind::Expense => CategoryKind::Expense,
			veritas_domain::CategoryKind::DebtPrincipal => CategoryKind::DebtPrincipal,
			veritas_domain::CategoryKind::Savings => CategoryKind::Savings,
		}
	}
}

impl From<CategoryKind> for veritas_domain::CategoryKind {
	fn from(kind: CategoryKind) -> Self {
		match kind {
			CategoryKind::Income => veritas_domain::CategoryKind::Income,
			CategoryKind::Expense => veritas_domain::CategoryKind::Expense,
			CategoryKind::DebtPrincipal => veritas_domain::CategoryKind::DebtPrincipal,
			CategoryKind::Savings => veritas_domain::CategoryKind::Savings,
		}
	}
}

/// Where CLS-4.1 files a loan payment's principal or a savings move.
/// Visible categories always win; v12's hidden cases come only when none
/// has the kind.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KindTarget {
	/// No category has the kind, visible or not: offer `createKindCategory`.
	None,
	One {
		category_id: String,
	},
	/// Several visible: the user picks.
	Several {
		category_ids: Vec<String>,
	},
	/// v12. One hidden match: confirm 'Show "{name}" again and use it?' (with
	/// the group when it is hidden too), then `reviveKindCategory`.
	OneHidden {
		category: HiddenCategoryMatch,
	},
	/// v12. One archived match: confirm 'Restore "{name}" and use it?', then
	/// `reviveKindCategory`; or "Create a new category" under a free name.
	OneArchived {
		category: HiddenCategoryMatch,
	},
	/// v12. Several hidden or archived matches, in budget order: list each
	/// with its group and "(hidden)" or "(archived)", plus "Create a new
	/// category". The pick is confirmed, then `reviveKindCategory`.
	SeveralHidden {
		categories: Vec<HiddenCategoryMatch>,
	},
}

/// v12. A category of the kind that isn't visible (CLS-4.1): hidden, in a
/// hidden group, or archived (`archived`, which reads "(archived)" over
/// "(hidden)"). Reviving it shows the category and its group again.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct HiddenCategoryMatch {
	pub category_id: String,
	pub name: String,
	pub group_id: String,
	pub group_name: String,
	pub group_is_hidden: bool,
	pub archived: bool,
}

impl From<veritas_engine::category_kinds::HiddenMatch> for HiddenCategoryMatch {
	fn from(found: veritas_engine::category_kinds::HiddenMatch) -> Self {
		HiddenCategoryMatch {
			category_id: found.category.to_string(),
			name: found.name,
			group_id: found.group.to_string(),
			group_name: found.group_name,
			group_is_hidden: found.group_hidden,
			archived: found.archived,
		}
	}
}

/// Where `createKindCategory` would put the new category. When
/// `group_is_hidden`, the shell asks before unhiding that group (CLS-4.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct KindCategoryPlan {
	pub group_name: String,
	pub group_is_hidden: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BalanceAfter {
	pub account_id: String,
	/// The account's total, as `accounts()` shows it.
	pub now: i64,
	pub after: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TransferPreview {
	pub from: BalanceAfter,
	pub to: BalanceAfter,
	/// v86, LN-17: what to ask, in place of `purpose`.
	pub question: Option<TransferQuestion>,
	/// From the budget into a loan (ST-9.1): offer the payment wizard.
	pub to_loan: bool,
}

/// A loan's terms (R-DEBT-1). `rateE8` is today's yearly rate times
/// 100,000,000 (v87; 9800000 is 9.80%), `payment` cents, `paymentDay` 1 to 31, `lender` the
/// lender payee's name.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanTerms {
	pub rate_e8: Option<i64>,
	pub payment: Option<i64>,
	pub payment_day: Option<u8>,
	pub lender: Option<String>,
}

impl From<&LoanTerms> for veritas_domain::LoanTerms {
	fn from(terms: &LoanTerms) -> Self {
		veritas_domain::LoanTerms {
			rate_e8: terms.rate_e8,
			payment: terms.payment.map(Money::from_minor),
			payment_day: terms.payment_day,
			lender: terms.lender.clone(),
		}
	}
}

impl From<veritas_domain::LoanTerms> for LoanTerms {
	fn from(terms: veritas_domain::LoanTerms) -> Self {
		LoanTerms {
			rate_e8: terms.rate_e8,
			payment: terms.payment.map(Money::minor),
			payment_day: terms.payment_day,
			lender: terms.lender,
		}
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum LoanPaymentProblem {
	/// v12. DEBT-2.2: interest, escrow and fees together are more than the
	/// payment, by `short_by`. Saving is refused. Was `InterestAbovePayment`.
	PaymentTooSmall { short_by: i64 },
	/// DEBT-2.3: "This pays off the loan and leaves a credit of $X". A warning.
	PaysOff { credit: i64 },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanPaymentPreview {
	/// What the other parts leave (DEBT-2.1).
	pub principal: i64,
	/// Owed the day before the payment (DEBT-1).
	pub outstanding: i64,
	/// "About $X of this is probably interest" (DEBT-4), when the rate is set
	/// and `due` is `nil`.
	pub estimate: Option<i64>,
	/// v87.
	pub due: Option<LoanPaymentDue>,
	pub rate_e8: Option<i64>,
	pub problem: Option<LoanPaymentProblem>,
	/// v12. What `fundPrincipal` would budget for this principal in the
	/// payment's month: the principal exactly (CLS-12.18 rule 5), clamped to
	/// what To Budget holds, as Actual's `transferAvailable`
	/// moves it. 0 means nothing would be budgeted.
	pub principal_funding: i64,
	/// v12. `principal_funding` before the clamp to To Budget. When `principal_funding` is smaller, show "Funded {funded} of
	/// {asked}" (DEBT-6 A.6).
	/// v86: what a gift or transit card's envelope already gives the principal
	/// is taken off both.
	pub principal_funding_asked: i64,
	/// v86. More than one of the loan's own transactions could be this
	/// payment, whether or not the draft says which.
	pub asks: Option<LoanSideQuestion>,
}

/// v87. What a loan whose interest is kept track of should have in this
/// payment.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanPaymentDue {
	/// Fill the interest field with it, with "about" before it. `nil` leaves
	/// it blank.
	pub interest: Option<i64>,
	pub blank: Option<LoanInterestBlank>,
	/// The draft's interest was already counted when it was added.
	pub counted_twice: Option<LoanInterestTwice>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LoanInterestBlank {
	/// Its interest is added to its balance, so this would count it twice.
	Added,
	/// A payment on `date` already has interest, which may be for these days.
	LaterPayment { date: String },
}

/// `amount` of the payment's interest was already added, through `through`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanInterestTwice {
	pub amount: i64,
	pub through: String,
	/// v88. What to fill in instead: the interest that is new, or more where
	/// less would pay the loan past what is owed. 0 when none is.
	pub new_interest: i64,
	/// v88. The later payments that already have interest for these days, oldest
	/// first.
	#[uniffi(default = [])]
	pub later_payments: Vec<LaterInterest>,
}

/// v88. The interest on a payment recorded for a later date.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LaterInterest {
	pub date: String,
	pub interest: i64,
}

impl From<veritas_rules::CountedTwice> for LoanInterestTwice {
	fn from(twice: veritas_rules::CountedTwice) -> Self {
		LoanInterestTwice {
			amount: twice.amount.minor(),
			through: twice.through.to_string(),
			new_interest: twice.new.minor(),
			later_payments: twice
				.later
				.iter()
				.map(|paid| LaterInterest {
					date: paid.on.to_string(),
					interest: paid.interest.minor(),
				})
				.collect(),
		}
	}
}

fn payment_due(due: loans::InterestDue) -> LoanPaymentDue {
	LoanPaymentDue {
		interest: due.interest.map(Money::minor),
		blank: due.why_blank.map(|why| match why {
			veritas_rules::NoPrefill::Added => LoanInterestBlank::Added,
			veritas_rules::NoPrefill::LaterPayment(date) => LoanInterestBlank::LaterPayment {
				date: date.to_string(),
			},
		}),
		counted_twice: due.counted_twice.map(Into::into),
	}
}

/// DEBT-3's pre-fill. Every field may be empty; fees are never pre-filled.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanPaymentDefaults {
	pub from_account_id: Option<String>,
	pub total: Option<i64>,
	pub interest: Option<i64>,
	pub escrow: Option<i64>,
	pub principal_category_id: Option<String>,
	pub interest_category_id: Option<String>,
	pub escrow_category_id: Option<String>,
}

/// What the wizard saves (DEBT-6). Amounts are positive cents. `id` names the
/// payment to replace when it is an existing split; otherwise it picks the
/// new payment's id, and `nil` lets the core pick. v12: a part's category is
/// needed only when the part isn't 0, interest's included, and
/// `fund_principal` also budgets the principal from To Budget into the
/// principal line's envelope in the payment's month, exactly
/// `LoanPaymentPreview.principal_funding` (A.6). It is `Invalid` on a draft
/// that replaces a payment.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanPaymentDraft {
	pub id: Option<String>,
	pub from_account_id: String,
	pub loan_account_id: String,
	pub date: String,
	pub total: i64,
	pub interest: i64,
	pub escrow: i64,
	pub fees: i64,
	pub principal_category_id: String,
	pub interest_category_id: Option<String>,
	pub escrow_category_id: Option<String>,
	pub fees_category_id: Option<String>,
	pub notes: Option<String>,
	pub cleared: bool,
	#[uniffi(default = false)]
	pub fund_principal: bool,
	/// v86. The answer when `LoanPaymentPreview.asks` has a question.
	#[uniffi(default = [])]
	pub sides: Vec<LoanSide>,
}

/// v86. More than one transaction already in a loan's account could be a
/// payment's other side. Ask which, and send the answer in `sides`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanSideQuestion {
	pub loan_account_id: String,
	pub loan_name: String,
	/// The nearest by date first.
	pub choices: Vec<LoanSideChoice>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanSideChoice {
	/// An opaque key. In a file's review the row may not be in the budget yet.
	pub id: String,
	pub date: String,
	pub payee: Option<String>,
	pub amount: i64,
}

/// v86. Which transaction in a loan's account a payment is. `nil` means none
/// of them, so the payment adds one.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoanSide {
	pub loan_account_id: String,
	pub transaction_id: Option<String>,
}

pub(crate) fn sides(sides: &[LoanSide]) -> veritas_rules::Sides {
	let sides = sides.iter().map(|side| {
		(
			AccountId::new(side.loan_account_id.as_str()),
			side.transaction_id.as_deref().map(TransactionId::new),
		)
	});
	sides.collect()
}

/// `row` finds what a choice's id names.
pub(crate) fn side_questions(
	data: &BudgetData,
	asks: &[veritas_rules::OtherSide],
	row: impl Fn(&TransactionId) -> Option<LoanSideChoice>,
) -> Vec<LoanSideQuestion> {
	let asks = asks.iter().map(|ask| LoanSideQuestion {
		loan_account_id: ask.loan.to_string(),
		loan_name: data
			.accounts
			.get(&ask.loan)
			.map(|account| account.name.clone())
			.unwrap_or_default(),
		choices: ask.rows.iter().filter_map(&row).collect(),
	});
	asks.collect()
}

pub(crate) fn entered_side(data: &BudgetData, id: &TransactionId) -> Option<LoanSideChoice> {
	let row = data.transactions.get(id)?;
	let payee = row.payee.as_ref().and_then(|id| {
		let id = data.resolve_payee(id).unwrap_or(id);
		data.payees.get(id)
	});
	Some(LoanSideChoice {
		id: id.to_string(),
		date: row.date.to_string(),
		payee: payee
			.map(|payee| payee.name.clone())
			.or_else(|| row.imported_payee.clone())
			.filter(|name| !name.is_empty()),
		amount: row.amount.minor(),
	})
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BalancePoint {
	pub date: String,
	pub balance: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BalanceHistory {
	pub points: Vec<BalancePoint>,
	pub change: Option<BalanceChange>,
}

/// v94, ST-9.7. `debt` is what a loan shows instead (ST-9.10).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct BalanceChange {
	pub tenths: i64,
	pub debt: Option<DebtChange>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct DebtChange {
	/// The size of the change, in tenths of a percent.
	pub tenths: i64,
	pub way: DebtWay,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DebtWay {
	Less,
	More,
	Same,
}

impl From<register::BalanceChange> for BalanceChange {
	fn from(change: register::BalanceChange) -> Self {
		BalanceChange {
			tenths: change.tenths,
			debt: change.debt.map(|debt| DebtChange {
				tenths: debt.tenths,
				way: match debt.way {
					register::DebtWay::Less => DebtWay::Less,
					register::DebtWay::More => DebtWay::More,
					register::DebtWay::Same => DebtWay::Same,
				},
			}),
		}
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TagSummary {
	pub name: String,
	pub color: Option<String>,
	pub hidden: bool,
	pub count: u64,
	/// v98. Its row in Actual's `tags` table, which a rename keeps. `nil` for
	/// one only written in notes.
	#[uniffi(default = None)]
	pub id: Option<String>,
}

/// v98. A tag in the tag list: a row of Actual's `tags` table.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ListedTag {
	pub id: String,
	pub name: String,
	pub color: Option<String>,
	/// `nil` when it has none or an empty one.
	pub description: Option<String>,
	pub hidden: bool,
	/// Transactions whose notes carry it.
	pub count: u64,
}

/// v98. The tag list, in Actual's order.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TagList {
	pub tags: Vec<ListedTag>,
	/// How many there are before the search.
	pub unfiltered: u64,
}

/// v40. One piece of a note: plain text, or a `#tag` (its name without the
/// `#`). Joining the segments doesn't always give the note back, because a
/// doubled `#` shows as one.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum NoteSegment {
	Text { content: String },
	Tag { name: String },
}

/// v40. What the tag autocomplete offers for the word under the cursor.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TagCompletion {
	/// UTF-16 offsets of that word in the text, its `#` included.
	pub range_start: u32,
	pub range_end: u32,
	/// Visible tags, best match first, at most 100.
	pub matches: Vec<TagSummary>,
	/// The name a "Create tag" row would make, when no visible tag has it.
	pub create: Option<String>,
}

/// v40. The text after a completion is accepted, and where the cursor goes
/// (a UTF-16 offset).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TagEdit {
	pub text: String,
	pub cursor: u32,
}

/// v98. Refuses a color no tag can have, as the commands that set one do.
#[uniffi::export]
pub fn check_tag_color(color: String) -> Result<(), FfiError> {
	Ok(tags::check_tag_color(&color)?)
}

/// v40. Notes split into text and tags, as Actual's notes display does for
/// tags. Links aren't detected.
#[uniffi::export]
pub fn parse_notes(text: String) -> Vec<NoteSegment> {
	tags::parse_notes(&text)
		.into_iter()
		.map(|segment| match segment {
			tags::NoteSegment::Text(content) => NoteSegment::Text { content },
			tags::NoteSegment::Tag(name) => NoteSegment::Tag { name },
		})
		.collect()
}

/// v40. Accepting `tag` for the word at `range_start..range_end` (UTF-16
/// offsets from `suggestTags`): `#tag` replaces it, with a space after unless
/// one already follows.
#[uniffi::export]
pub fn apply_tag_completion(
	text: String,
	range_start: u32,
	range_end: u32,
	tag: String,
) -> TagEdit {
	let edit = tags::apply_tag_completion(&text, range_start as usize, range_end as usize, &tag);
	TagEdit {
		text: edit.text,
		cursor: u32::try_from(edit.cursor).unwrap_or(u32::MAX),
	}
}

fn tag_summary(tag: register::TagSummary) -> TagSummary {
	TagSummary {
		name: tag.name,
		color: tag.color,
		hidden: tag.hidden,
		count: tag.count as u64,
		id: tag.id.map(|id| id.to_string()),
	}
}

fn parts(total: i64, interest: i64, escrow: i64, fees: i64) -> loans::Parts {
	loans::Parts {
		total: money(total),
		interest: money(interest),
		escrow: money(escrow),
		fees: money(fees),
	}
}

fn text(id: Option<impl ToString>) -> Option<String> {
	id.map(|id| id.to_string())
}

pub(crate) fn set_loan_terms(
	data: &BudgetData,
	account_id: &str,
	terms: &LoanTerms,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	loans::set_loan_terms(
		data,
		&AccountId::new(account_id),
		&terms.into(),
		today,
		crate::commands::now_ms(),
	)
}

pub(crate) fn record_loan_payment(
	data: &BudgetData,
	draft: &LoanPaymentDraft,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let draft = core_draft(draft)?;
	loans::record_payment(data, &draft, &RuleBook::new(data), today, now_ms).map(|(rows, _)| rows)
}

fn core_draft(draft: &LoanPaymentDraft) -> Result<loans::PaymentDraft, CoreError> {
	Ok(loans::PaymentDraft {
		id: draft.id.as_deref().map(TransactionId::new),
		from: AccountId::new(draft.from_account_id.as_str()),
		loan: AccountId::new(draft.loan_account_id.as_str()),
		date: civil_date(&draft.date)?,
		parts: parts(draft.total, draft.interest, draft.escrow, draft.fees),
		principal_category: CategoryId::new(draft.principal_category_id.as_str()),
		interest_category: draft.interest_category_id.as_deref().map(CategoryId::new),
		escrow_category: draft.escrow_category_id.as_deref().map(CategoryId::new),
		fees_category: draft.fees_category_id.as_deref().map(CategoryId::new),
		notes: draft.notes.clone(),
		cleared: draft.cleared,
		fund_principal: draft.fund_principal,
		sides: sides(&draft.sides),
	})
}

fn date(text: &str) -> Result<CivilDate, CoreError> {
	civil_date(text)
}

/// v9. What was typed in a loan's rate field, in basis points: `"9.8"`,
/// `"9.80"` and `"9.80%"` are all 980. Arithmetic works as in an amount
/// field; `style` decides the decimal separator. Negative is `Invalid`.
#[uniffi::export]
pub fn evaluate_rate(text: String, style: NumberStyle) -> Result<i64, FfiError> {
	let trimmed = text.trim();
	let number = trimmed
		.strip_suffix('%')
		.unwrap_or(trimmed)
		.trim()
		.to_owned();
	let rate = crate::evaluate_amount(number, style).map_err(|_| FfiError::Invalid {
		message: "We can't read that as a rate. Enter a percent, such as 6.25.".to_owned(),
	})?;
	if rate < 0 {
		return Err(FfiError::Invalid {
			message: "A rate can't be negative.".to_owned(),
		});
	}
	Ok(rate)
}

#[uniffi::export]
impl Session {
	/// v9. Move money's sheet (R-XFER-1, R-XFER-4): both balances before and
	/// after moving `amount` (positive cents), whether to ask what the move
	/// was for, and whether it pays a loan.
	pub fn transfer_preview(
		&self,
		from_account_id: String,
		to_account_id: String,
		amount: i64,
	) -> Result<TransferPreview, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let preview = transfers::transfer_preview(
				data,
				&AccountId::new(from_account_id.as_str()),
				&AccountId::new(to_account_id.as_str()),
				money(amount),
				session.today(),
			)?;
			let side = |side: transfers::BalanceAfter| BalanceAfter {
				account_id: side.account.to_string(),
				now: side.now.minor(),
				after: side.after.minor(),
			};
			Ok(TransferPreview {
				from: side(preview.from),
				to: side(preview.to),
				question: preview
					.question
					.map(|asked| crate::bill_tools::question(data, asked)),
				to_loan: preview.to_loan,
			})
		})
	}

	/// v9. CLS-4.1: the visible categories of `kind`, which must be
	/// `debtPrincipal` or `savings`; v12 adds the hidden and archived ones
	/// when none is visible.
	pub fn kind_target(&self, kind: CategoryKind) -> Result<KindTarget, FfiError> {
		self.core.call(|session| {
			Ok(match kinds::kind_target(session.data()?, kind.into())? {
				CoreKindTarget::None => KindTarget::None,
				CoreKindTarget::One(id) => KindTarget::One {
					category_id: id.to_string(),
				},
				CoreKindTarget::Several(ids) => KindTarget::Several {
					category_ids: ids.iter().map(ToString::to_string).collect(),
				},
				CoreKindTarget::OneHidden(found) => KindTarget::OneHidden {
					category: found.into(),
				},
				CoreKindTarget::OneArchived(found) => KindTarget::OneArchived {
					category: found.into(),
				},
				CoreKindTarget::SeveralHidden(all) => KindTarget::SeveralHidden {
					categories: all.into_iter().map(Into::into).collect(),
				},
			})
		})
	}

	/// v9. CLS-4.1's confirm step before `createKindCategory`: the group the
	/// new category goes in, and whether it exists but is hidden.
	pub fn kind_category_plan(&self, kind: CategoryKind) -> Result<KindCategoryPlan, FfiError> {
		self.core.call(|session| {
			let plan = kinds::kind_category_plan(session.data()?, kind.into())?;
			Ok(KindCategoryPlan {
				group_name: plan.group_name,
				group_is_hidden: plan.group_is_hidden,
			})
		})
	}

	/// v9. CLS-3.3's confirm step: how many rows change classification if
	/// the category takes `kind`. Errors as `setCategoryKind` would.
	pub fn kind_change_preview(
		&self,
		category_id: String,
		kind: CategoryKind,
	) -> Result<u64, FfiError> {
		self.core.call(|session| {
			kinds::kind_change_preview(
				session.data()?,
				&CategoryId::new(category_id.as_str()),
				kind.into(),
			)
			.map(|count| count as u64)
		})
	}

	/// v9. A loan's terms, or `nil` when the account isn't in Loans (ST-9.1).
	pub fn loan_terms(&self, account_id: String) -> Result<Option<LoanTerms>, FfiError> {
		self.core.call(|session| {
			loans::loan_terms(
				session.data()?,
				&AccountId::new(account_id.as_str()),
				session.today(),
			)
			.map(|terms| terms.map(Into::into))
		})
	}

	/// v9. The wizard's live arithmetic (DEBT-2, DEBT-4). v86: takes the
	/// draft, which may still miss an envelope (an empty id).
	pub fn loan_payment_preview(
		&self,
		payment: LoanPaymentDraft,
	) -> Result<LoanPaymentPreview, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let preview = loans::payment_preview(data, &core_draft(&payment)?, session.today())?;
			let asked = preview.asks.or(preview.answered);
			let asks = side_questions(data, asked.as_slice(), |id| entered_side(data, id));
			Ok(LoanPaymentPreview {
				principal: preview.principal.minor(),
				outstanding: preview.outstanding.minor(),
				estimate: preview.estimate.map(Money::minor),
				due: preview.due.map(payment_due),
				rate_e8: preview.rate_e8,
				principal_funding: preview.principal_funding.minor(),
				principal_funding_asked: preview.principal_funding_asked.minor(),
				asks: asks.into_iter().next(),
				problem: preview.problem.map(|problem| match problem {
					loans::PaymentProblem::PaymentTooSmall { short_by } => {
						LoanPaymentProblem::PaymentTooSmall {
							short_by: short_by.minor(),
						}
					}
					loans::PaymentProblem::PaysOff { credit } => LoanPaymentProblem::PaysOff {
						credit: credit.minor(),
					},
				}),
			})
		})
	}

	/// v9. DEBT-3's pre-fill for a payment dated `today`, cap included.
	pub fn loan_payment_defaults(
		&self,
		loan_account_id: String,
		today: String,
	) -> Result<LoanPaymentDefaults, FfiError> {
		self.core.call(|session| {
			let today = date(&today)?;
			session.set_today(today);
			let defaults = loans::payment_defaults(
				session.data()?,
				&AccountId::new(loan_account_id.as_str()),
				today,
			)?;
			Ok(LoanPaymentDefaults {
				from_account_id: text(defaults.from),
				total: defaults.total.map(Money::minor),
				interest: defaults.interest.map(Money::minor),
				escrow: defaults.escrow.map(Money::minor),
				principal_category_id: text(defaults.principal_category),
				interest_category_id: text(defaults.interest_category),
				escrow_category_id: text(defaults.escrow_category),
			})
		})
	}

	/// v9. End-of-day balances over `from...to` (`YYYY-MM-DD`, inclusive).
	/// v63: `change` is `nil` for an account with values (VAL-9.3).
	pub fn balance_history(
		&self,
		account_id: String,
		from: String,
		to: String,
	) -> Result<BalanceHistory, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let account = AccountId::new(account_id.as_str());
			let history = register::balance_history(data, &account, date(&from)?, date(&to)?)?;
			let valued = veritas_session::valuations::has_valuations(data, &account);
			Ok(BalanceHistory {
				points: history
					.points
					.iter()
					.map(|point| BalancePoint {
						date: point.date.to_string(),
						balance: point.balance.minor(),
					})
					.collect(),
				change: history.change.filter(|_| !valued).map(Into::into),
			})
		})
	}

	/// v67. The summed end-of-day balance of every account a combined
	/// register lists, over `from...to`, from the rows its totals sum, so the
	/// last point is the header's balance. `change` is always `nil`: a sum of
	/// assets and liabilities can cross zero (ST-12.8).
	pub fn register_balance_history(
		&self,
		scope: crate::accounts::RegisterScope,
		from: String,
		to: String,
	) -> Result<BalanceHistory, FfiError> {
		if let crate::accounts::RegisterScope::Account { account_id } = scope {
			return self.balance_history(account_id, from, to);
		}
		self.core.call(|session| {
			let history = register::scope_balance_history(
				session.data()?,
				&crate::accounts::core_scope(&scope),
				date(&from)?,
				date(&to)?,
			)?;
			Ok(BalanceHistory {
				points: history
					.points
					.iter()
					.map(|point| BalancePoint {
						date: point.date.to_string(),
						balance: point.balance.minor(),
					})
					.collect(),
				change: None,
			})
		})
	}

	/// v79. The earliest date, `today` or before, among the rows the scope's
	/// balance sums, where a graph over all dates starts. `nil` with none.
	pub fn register_first_date(
		&self,
		scope: crate::accounts::RegisterScope,
		today: String,
	) -> Result<Option<String>, FfiError> {
		self.core.call(|session| {
			let first = register::first_date(
				session.data()?,
				&crate::accounts::core_scope(&scope),
				date(&today)?,
			);
			Ok(first.map(|date| date.to_string()))
		})
	}

	/// v9. Every tag, most used first.
	pub fn tags(&self) -> Result<Vec<TagSummary>, FfiError> {
		self.core.call(|session| {
			Ok(register::tag_summaries(session.data()?)
				.into_iter()
				.map(tag_summary)
				.collect())
		})
	}

	/// v98. The tags with a row in Actual's `tags` table whose names hold
	/// `search`, without regard to case or accents. One only written in notes
	/// isn't there until `discoverTags`.
	pub fn tag_list(&self, search: String, with_hidden: bool) -> Result<TagList, FfiError> {
		self.core.call(|session| {
			let list = tags::tag_list(session.data()?, &search, with_hidden);
			Ok(TagList {
				tags: list
					.tags
					.into_iter()
					.map(|tag| ListedTag {
						id: tag.id.to_string(),
						name: tag.name,
						color: tag.color,
						description: tag.description,
						hidden: tag.hidden,
						count: tag.count as u64,
					})
					.collect(),
				unfiltered: list.unfiltered as u64,
			})
		})
	}

	/// v40. The tag autocomplete for the word the cursor ends, `cursor` a
	/// UTF-16 offset into `text`. `nil` unless that word starts with `#`.
	pub fn suggest_tags(
		&self,
		text: String,
		cursor: u32,
	) -> Result<Option<TagCompletion>, FfiError> {
		self.core.call(|session| {
			Ok(
				tags::suggest_tags(session.data()?, &text, cursor as usize).map(|found| {
					TagCompletion {
						range_start: u32::try_from(found.range_start).unwrap_or(u32::MAX),
						range_end: u32::try_from(found.range_end).unwrap_or(u32::MAX),
						matches: found.matches.into_iter().map(tag_summary).collect(),
						create: found.create,
					}
				}),
			)
		})
	}
}
