//! The rows a card's own forms write: money loaded, spent, and corrected.
//! The budget that moves with them is `set_asides`' alone.

use std::borrow::Cow;

use veritas_domain::{
	AccountId, BudgetData, Card, CardId, CardKind, CategoryId, CategoryKind, CivilDate, CoreError,
	Money, PayeeId, Row, SplitRole, TransactionId,
};
use veritas_engine::{BudgetEditor, Envelope, EnvelopeSheet};
use veritas_rules::RuleBook;

use super::cards::{find, invalid, is_pickable, stored_value};
use super::set_asides::{live, load_ahead, usable_envelope};
use super::words;
use crate::transactions::{self, Draft, Line, alive, payee_named, storable, transfer_payee};
use crate::writes::applied;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CardPayee {
	Existing(PayeeId),
	Named(String),
}

/// Money put on a card. `amount` is above 0, or 0 for a new card with nothing
/// on it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Load {
	pub amount: Money,
	pub date: CivilDate,
	pub source: LoadSource,
	pub payee: Option<CardPayee>,
	pub notes: Option<String>,
}

/// GC-3: where the value came from.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LoadSource {
	/// Only on a card being added.
	AlreadyHad,
	/// A gift, an employer, a promotion.
	Income { category: CategoryId },
	Bought {
		paid_from: AccountId,
		/// GC-3.2: a fee and its envelope, on the paying account.
		fee: Option<(Money, CategoryId)>,
		/// The place the budget moves from (GC-2.4). To Budget when nothing
		/// was chosen and it holds the whole load.
		budget_from: Option<Envelope>,
	},
	/// A refund or store credit, in the original purchase's envelope.
	Refund { category: CategoryId },
	/// Rewards, or value above what was paid. The card envelope when `None`.
	Rewards { category: Option<CategoryId> },
}

impl Load {
	pub fn already_had(amount: Money, date: CivilDate) -> Self {
		Load {
			amount,
			date,
			source: LoadSource::AlreadyHad,
			payee: None,
			notes: None,
		}
	}

	pub(crate) fn is_opening(&self) -> bool {
		self.source == LoadSource::AlreadyHad || self.amount == Money::ZERO
	}

	pub(crate) fn budget_from(&self) -> Option<&Envelope> {
		match &self.source {
			LoadSource::Bought { budget_from, .. } => budget_from.as_ref(),
			_ => None,
		}
	}
}

/// A purchase, or a ride. `amount` is the whole of it, above 0.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Purchase {
	pub id: TransactionId,
	pub amount: Money,
	pub date: CivilDate,
	pub payee: Option<CardPayee>,
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
	/// GC-4.2: the part another account paid, as a row of its own.
	pub rest: Option<PaidAnotherWay>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaidAnotherWay {
	pub id: TransactionId,
	pub account: AccountId,
	pub amount: Money,
}

/// TR-2.2: a reload of a card counted when it's loaded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountedReload {
	pub id: TransactionId,
	pub amount: Money,
	pub date: CivilDate,
	pub paid_from: AccountId,
	/// The card's usual envelope when `None`.
	pub category: Option<CategoryId>,
	pub payee: Option<CardPayee>,
	pub notes: Option<String>,
}

/// WAL-2: a card's balance as of `on`, over the rows CLS-1 counts.
pub(crate) fn balance_on(
	data: &BudgetData,
	account: &AccountId,
	on: CivilDate,
) -> Result<Money, CoreError> {
	Money::checked_sum(
		data.transactions
			.values()
			.filter(|row| row.account == *account && row.date <= on)
			.filter(|row| row.split != SplitRole::Parent && alive(data, row))
			.map(|row| row.amount),
	)
}

pub(crate) fn add_money(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	id: &CardId,
	row: &TransactionId,
	load: &Load,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let (card, _) = stored_value(data, id)?;
	if load.source == LoadSource::AlreadyHad {
		return Err(invalid(words::ALREADY_HAD_IS_FOR_NEW));
	}
	load_rows(data, sheet, &card, load, Some(row), now_ms)
}

pub(crate) fn load_rows(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	card: &Card,
	load: &Load,
	row: Option<&TransactionId>,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let account = card
		.account
		.as_ref()
		.ok_or_else(|| invalid(words::NOT_FOR_THIS_KIND))?;
	check_new(data, row)?;
	let amount = above_zero(load.amount)?;
	let (mut rows, payee) = payee_rows(data, load.payee.as_ref())?;
	let draft = |category: CategoryId| Draft {
		id: row.cloned(),
		account: account.clone(),
		date: load.date,
		amount,
		payee: payee.clone(),
		category: Some(category),
		notes: load.notes.clone(),
		cleared: false,
		splits: Vec::new(),
	};
	let draft = match &load.source {
		LoadSource::AlreadyHad => return Err(invalid(words::ALREADY_HAD_IS_FOR_NEW)),
		LoadSource::Income { category } => {
			let is_income = data
				.categories
				.get(category)
				.is_some_and(|found| !found.tombstone)
				&& data.category_kind(category) == CategoryKind::Income;
			if !is_income {
				return Err(invalid(words::PICK_INCOME));
			}
			draft(category.clone())
		}
		LoadSource::Refund { category } => draft(spending(data, category)?),
		LoadSource::Rewards { category } => draft(spending_or_own(data, card, category.as_ref())?),
		LoadSource::Bought {
			paid_from,
			fee,
			budget_from,
		} => {
			check_can_pay(data, paid_from, Some(account))?;
			let sender_has_envelope = data
				.stored_value_card(paid_from)
				.is_some_and(|sender| usable_envelope(data, sender).is_some());
			// GC-2.4a: its budget moves from the card it is loaded from.
			if !sender_has_envelope {
				check_source(data, sheet, card, load, budget_from.as_ref())?;
			}
			let to_card = transfer_payee(data, account).ok_or_else(|| CoreError::NotFound {
				entity: "transfer payee",
				id: account.to_string(),
			})?;
			let paid = amount.checked_neg()?;
			let (amount, splits) = match fee {
				None => (paid, Vec::new()),
				Some((fee, category)) => {
					let fee = above_zero(*fee)?.checked_neg()?;
					let line = |amount, payee, category| Line {
						id: None,
						amount,
						payee,
						category,
						notes: None,
					};
					(
						storable(paid.checked_add(fee)?)?,
						vec![
							line(paid, Some(to_card.clone()), None),
							line(fee, payee.clone(), Some(spending(data, category)?)),
						],
					)
				}
			};
			Draft {
				account: paid_from.clone(),
				amount,
				// A split's own payee is the store's, and its first line is
				// the transfer.
				payee: if splits.is_empty() {
					Some(to_card)
				} else {
					payee.clone()
				},
				category: None,
				splits,
				..draft(CategoryId::new(""))
			}
		}
	};
	let with_payee = applied(data, &rows);
	let book = RuleBook::new(&with_payee);
	let planned = match load.source {
		// The bill or paycheck it matches is linked by its rule, as when the
		// row is typed (loans.md LN-5.10).
		LoadSource::Bought { .. } | LoadSource::Income { .. } => {
			transactions::add(&with_payee, &draft, &book, now_ms)?
		}
		_ => transactions::insert(&with_payee, &draft, Some(&book), now_ms)?,
	};
	rows.extend(planned.rows);
	check_kept(&rows)?;
	Ok(rows)
}

/// A rule can delete what it matches, and then nothing would be written.
fn check_kept(rows: &[Row]) -> Result<(), CoreError> {
	let kept = |row: &Row| matches!(row, Row::Transaction(row) if !row.tombstone);
	if rows.iter().any(kept) {
		Ok(())
	} else {
		Err(invalid(words::RULE_DELETES_IT))
	}
}

/// The place a load from the person's own money is budgeted, when it can be
/// chosen for them (GC-2.4, TR-3.1). `None` asks them. `account` is the
/// card's, or `None` for one being added.
pub fn default_load_source(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	kind: CardKind,
	account: Option<&AccountId>,
	envelope: Option<&CategoryId>,
	amount: Money,
	date: CivilDate,
) -> Result<Option<Envelope>, CoreError> {
	let envelope = envelope.and_then(|envelope| live(data, envelope));
	let envelope = envelope.as_ref();
	let (arrives, needed) = load_ahead(data, sheet, account, envelope, amount, date)?;
	if let (CardKind::Transit, Some(envelope), Money::ZERO) = (kind, envelope, needed) {
		return Ok(Some(Envelope::Category(envelope.clone())));
	}
	let held = BudgetEditor::new(data, sheet).to_budget(date.year_month());
	Ok((held >= arrives.minor()).then_some(Envelope::ToBudget))
}

fn check_source(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	card: &Card,
	load: &Load,
	source: Option<&Envelope>,
) -> Result<(), CoreError> {
	let Some(envelope) = usable_envelope(data, card) else {
		return Ok(());
	};
	match source {
		Some(Envelope::Category(category)) if !is_pickable(data, category) => {
			Err(invalid(words::PICK_ENVELOPE))
		}
		Some(_) => Ok(()),
		None => default_load_source(
			data,
			sheet,
			card.kind,
			card.account.as_ref(),
			Some(&envelope),
			load.amount,
			load.date,
		)?
		.map(|_| ())
		.ok_or_else(|| invalid(words::PICK_SOURCE)),
	}
}

/// A purchase on the card, through the rules a typed row runs, and the part
/// another account paid.
pub(crate) fn purchase(
	data: &BudgetData,
	id: &CardId,
	purchase: &Purchase,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let (_, account) = stored_value(data, id)?;
	check_new(data, Some(&purchase.id))?;
	let whole = above_zero(purchase.amount)?;
	let category = purchase
		.category
		.as_ref()
		.map(|category| spending(data, category))
		.transpose()?;
	let (mut rows, payee) = payee_rows(data, purchase.payee.as_ref())?;
	let mut paid = vec![(purchase.id.clone(), account.id.clone(), whole)];
	if let Some(rest) = &purchase.rest {
		check_new(data, Some(&rest.id))?;
		check_can_pay(data, &rest.account, Some(&account.id))?;
		if rest.id == purchase.id {
			return Err(invalid(words::ALREADY_RECORDED));
		}
		if rest.amount <= Money::ZERO || rest.amount >= whole {
			return Err(invalid(words::REST_TOO_BIG));
		}
		paid[0].2 = whole.checked_sub(rest.amount)?;
		paid.push((rest.id.clone(), rest.account.clone(), rest.amount));
	}
	let payers = paid.len();
	let mut so_far = with(data, &rows);
	let mut saved = Vec::new();
	for (id, account, amount) in paid {
		let draft = Draft {
			id: Some(id),
			account,
			date: purchase.date,
			amount: amount.checked_neg()?,
			payee: payee.clone(),
			category: category.clone(),
			notes: purchase.notes.clone(),
			cleared: false,
			splits: Vec::new(),
		};
		let planned = transactions::add(&so_far, &draft, &RuleBook::new(&so_far), now_ms)?;
		saved.push(planned.id);
		if saved.len() < payers {
			crate::writes::apply(so_far.to_mut(), &planned.rows);
		}
		rows.extend(planned.rows);
	}
	check_kept(&rows)?;
	let learned = transactions::learn_categories(data, &rows, &saved, today)?;
	rows.extend(learned);
	Ok(rows)
}

/// `data` with `rows` applied, borrowed when there are none, so a large budget
/// isn't cloned to plan the first row (R-PERF-2).
fn with<'a>(data: &'a BudgetData, rows: &[Row]) -> Cow<'a, BudgetData> {
	if rows.is_empty() {
		Cow::Borrowed(data)
	} else {
		Cow::Owned(applied(data, rows))
	}
}

/// GC-4.6: one row for the difference between what the card says and what the
/// books say, and nothing when they agree. `seen` is the balance the form
/// showed, so an answer to an old figure is refused.
#[expect(clippy::too_many_arguments, reason = "one form's fields and the clock")]
pub(crate) fn update_balance(
	data: &BudgetData,
	id: &CardId,
	row: Option<&TransactionId>,
	says: Money,
	seen: Money,
	category: Option<&CategoryId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let (card, account) = stored_value(data, id)?;
	check_new(data, row)?;
	if says < Money::ZERO {
		return Err(invalid(words::BELOW_ZERO));
	}
	let balance = balance_on(data, &account.id, today)?;
	if balance != seen {
		return Err(invalid(words::BALANCE_CHANGED));
	}
	let difference = storable(says.checked_sub(balance)?)?;
	if difference == Money::ZERO {
		return Ok(Vec::new());
	}
	let draft = Draft {
		id: row.cloned(),
		account: account.id.clone(),
		date: today,
		amount: difference,
		payee: None,
		category: Some(spending_or_own(data, &card, category)?),
		notes: Some(words::BALANCE_UPDATED.to_owned()),
		cleared: true,
		splits: Vec::new(),
	};
	Ok(transactions::insert(data, &draft, None, now_ms)?.rows)
}

/// GC-4.5: how much of a purchase of `amount` the card can't pay.
pub fn shortfall(
	data: &BudgetData,
	id: &CardId,
	amount: Money,
	today: CivilDate,
) -> Result<Money, CoreError> {
	let (_, account) = stored_value(data, id)?;
	let held = balance_on(data, &account.id, today)?.max(Money::ZERO);
	Ok(amount.checked_sub(held)?.max(Money::ZERO))
}

/// GC-4.6: what Update Balance writes for a card that says `says`.
pub fn balance_difference(
	data: &BudgetData,
	id: &CardId,
	says: Money,
	today: CivilDate,
) -> Result<Money, CoreError> {
	let (_, account) = stored_value(data, id)?;
	says.checked_sub(balance_on(data, &account.id, today)?)
}

pub(crate) fn counted_reload(
	data: &BudgetData,
	id: &CardId,
	reload: &CountedReload,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	if card.kind != CardKind::Transit || card.account.is_some() {
		return Err(invalid(words::NOT_FOR_THIS_KIND));
	}
	check_new(data, Some(&reload.id))?;
	check_can_pay(data, &reload.paid_from, None)?;
	let amount = above_zero(reload.amount)?;
	let category = spending_or_own(data, &card, reload.category.as_ref())?;
	let (mut rows, payee) = payee_rows(data, reload.payee.as_ref())?;
	let with_payee = with(data, &rows);
	let draft = Draft {
		id: Some(reload.id.clone()),
		account: reload.paid_from.clone(),
		date: reload.date,
		amount: amount.checked_neg()?,
		payee,
		category: Some(category),
		notes: reload.notes.clone(),
		cleared: false,
		splits: Vec::new(),
	};
	let planned = transactions::add(&with_payee, &draft, &RuleBook::new(&with_payee), now_ms)?;
	rows.extend(planned.rows);
	check_kept(&rows)?;
	let learned = transactions::learn_categories(data, &rows, &[planned.id], today)?;
	rows.extend(learned);
	Ok(rows)
}

/// A second press carries the same row id, which is in the books by then.
fn check_new(data: &BudgetData, id: Option<&TransactionId>) -> Result<(), CoreError> {
	if id.is_some_and(|id| data.transactions.contains_key(id)) {
		return Err(invalid(words::ALREADY_RECORDED));
	}
	Ok(())
}

fn above_zero(amount: Money) -> Result<Money, CoreError> {
	if amount <= Money::ZERO {
		return Err(invalid(words::AMOUNT_NEEDED));
	}
	storable(amount)
}

/// An open account in the budget, and not the card itself.
fn check_can_pay(
	data: &BudgetData,
	from: &AccountId,
	card: Option<&AccountId>,
) -> Result<(), CoreError> {
	let fits = data.accounts.get(from).is_some_and(|account| {
		!account.tombstone && !account.closed && !account.off_budget && Some(from) != card
	});
	fits.then_some(())
		.ok_or_else(|| invalid(words::PICK_PAYING_ACCOUNT))
}

fn spending(data: &BudgetData, category: &CategoryId) -> Result<CategoryId, CoreError> {
	if is_pickable(data, category) {
		Ok(category.clone())
	} else {
		Err(invalid(words::PICK_ENVELOPE))
	}
}

fn spending_or_own(
	data: &BudgetData,
	card: &Card,
	category: Option<&CategoryId>,
) -> Result<CategoryId, CoreError> {
	match category {
		Some(category) => spending(data, category),
		None => usable_envelope(data, card).ok_or_else(|| invalid(words::PICK_ENVELOPE)),
	}
}

fn payee_rows(
	data: &BudgetData,
	payee: Option<&CardPayee>,
) -> Result<(Vec<Row>, Option<PayeeId>), CoreError> {
	match payee {
		None => Ok((Vec::new(), None)),
		Some(CardPayee::Existing(id)) => Ok((Vec::new(), Some(id.clone()))),
		Some(CardPayee::Named(name)) => {
			let (rows, id) = payee_named(data, name)?;
			Ok((rows, Some(id)))
		}
	}
}
