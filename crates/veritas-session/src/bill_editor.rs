//! The bill editor (docs/finance/bills.md BL-9): what it shows for an item as
//! it stands, and what it saves.

use veritas_domain::{
	AccountId, BudgetData, Category, CategoryId, CategoryKind, CategoryMeta, CivilDate, CoreError,
	Filing, Money, Row, ScheduleId,
};
use veritas_rules::{
	Bill, BillAmount, EnvelopeChoice, Happens, LinkedRows, NextDate, NextSplit, Parties, Party,
	Placed, SplitOffer, bill_from_schedule,
};

use crate::filing::{allowed, default_filing, filing};

/// An item in the editor. `bill`'s account, payee and sign are left to `parties`.
#[derive(Clone, Copy, Debug)]
pub struct Editing<'a> {
	/// `None` for a new one.
	pub id: Option<&'a ScheduleId>,
	pub bill: &'a Bill,
	/// `None` reads them from `bill`.
	pub parties: Option<&'a Parties>,
	/// Type as the person picked it. `None` keeps where it is.
	pub filed_as: Option<Filing>,
	/// They pressed Split Off the Interest.
	pub splits_interest: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Form {
	pub filing: Filing,
	/// What Type offers: what the direction allows, and `filing`.
	pub filings: Vec<Filing>,
	pub parties: Parties,
	pub envelopes: EnvelopeChoice,
	/// The stored envelope is for money going another way (rule 8).
	pub drops_envelope: bool,
	/// The bill's own account takes the money.
	pub receives: bool,
	/// The loan the bill pays, kept on the paying side (LN-2).
	pub loan: Option<AccountId>,
	/// What a post adds, as a magnitude.
	pub adds: Money,
	/// Split Off the Interest is offered (rule 10).
	pub split: Option<SplitPreview>,
}

/// Rule 13: what the form says before the split is saved.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SplitPreview {
	/// All of the payment, as a magnitude. 0 until an amount is entered.
	pub whole: Money,
	/// The next payment's parts, when they can be worked out.
	pub next: Option<NextParts>,
	/// The next payment won't add itself.
	pub asks: bool,
}

const NO_AMOUNT_YET: SplitPreview = SplitPreview {
	whole: Money::ZERO,
	next: None,
	asks: false,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NextParts {
	pub interest: Money,
	pub escrow: Money,
	pub principal: Money,
}

/// What a save writes for the bill itself.
#[derive(Clone, Debug, PartialEq)]
pub struct Saved {
	pub rows: Vec<Row>,
	pub bill: Bill,
	/// For [`crate::filing::editor_rows`]. `None` leaves what is stored.
	pub filed_as: Option<Filing>,
}

const SPLIT_GONE: &str = "This bill or one of its accounts changed while this was open, so we saved nothing and the interest can't be split off now. Save again to keep your other changes.";

struct Stored {
	bill: Bill,
	filing: Filing,
}

fn stored(
	data: &BudgetData,
	linked: &LinkedRows,
	id: Option<&ScheduleId>,
	today: CivilDate,
) -> Result<Option<Stored>, CoreError> {
	let Some(id) = id else { return Ok(None) };
	let bill = data
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
		.and_then(|schedule| bill_from_schedule(schedule, data.rules.get(&schedule.rule)?, data));
	bill.map(|view| {
		Ok(Stored {
			bill: view.bill,
			filing: filing(data, linked, id, today)?,
		})
	})
	.transpose()
}

/// The form for an item whose rows aren't all filled in yet: as if the money
/// went between the budget and nobody yet, and an empty amount were a cent.
fn placed_so_far(
	parties: &Parties,
	bill: &Bill,
	before: Option<(&Bill, &Parties)>,
	data: &BudgetData,
) -> Result<Placed, CoreError> {
	let bill = Bill {
		amount: match bill.amount {
			amount if amount.posted() == Money::ZERO => BillAmount::Exact(Money::from_minor(1)),
			amount => amount,
		},
		..bill.clone()
	};
	match parties.place(bill.clone(), before, data) {
		Err(CoreError::Invalid(_)) => {
			let so_far = Parties {
				happens: match parties.from {
					Some(Party::Account(_)) => Happens::PaySomeone,
					_ => Happens::GetPaid,
				},
				from: parties.from.clone(),
				to: parties
					.to
					.clone()
					.filter(|to| Some(to) != parties.from.as_ref()),
			};
			so_far.place(bill, before, data)
		}
		placed => placed,
	}
}

pub fn form(data: &BudgetData, editing: Editing<'_>, today: CivilDate) -> Result<Form, CoreError> {
	let linked = LinkedRows::new(data);
	let stored = stored(data, &linked, editing.id, today)?;
	let filed = editing
		.filed_as
		.or(stored.as_ref().map(|stored| stored.filing))
		.unwrap_or(Filing::Bill);
	let mut parties = editing
		.parties
		.cloned()
		.unwrap_or_else(|| editing.bill.parties(filed, data));
	parties.happens = parties.filed(filed);
	let before = stored
		.as_ref()
		.map(|stored| (&stored.bill, stored.bill.parties(filed, data)));
	let before = before.as_ref().map(|(bill, parties)| (*bill, parties));
	let placed = placed_so_far(&parties, editing.bill, before, data)?;
	let route = placed.bill.route(data);
	let mut filings = allowed(route.direction).to_vec();
	if !filings.contains(&filed) {
		filings.push(filed);
		filings.sort();
	}
	let from_loan = match &parties.from {
		Some(Party::Account(from)) => veritas_rules::is_loan(data, &linked, from, today)?,
		_ => false,
	};
	let unchanged = before.filter(|(_, before)| **before == parties);
	let split = match (editing.id, unchanged) {
		(Some(id), Some(_)) => {
			let split = split_preview(data, &linked, id, &placed.bill, today)?;
			let is_empty = editing.bill.amount.posted() == Money::ZERO;
			split.map(|split| if is_empty { NO_AMOUNT_YET } else { split })
		}
		_ => None,
	};
	Ok(Form {
		filing: filed,
		filings,
		envelopes: placed
			.bill
			.envelope_choice(parties.happens, from_loan, data),
		drops_envelope: placed.drops_envelope,
		receives: placed.bill.amount.posted() > Money::ZERO,
		loan: loan_paid(data, &linked, &placed.bill, today)?,
		adds: magnitude(editing.bill.amount.posted()),
		split,
		parties,
	})
}

fn magnitude(amount: Money) -> Money {
	Money::from_minor(amount.minor().saturating_abs())
}

fn loan_paid(
	data: &BudgetData,
	linked: &LinkedRows,
	bill: &Bill,
	today: CivilDate,
) -> Result<Option<AccountId>, CoreError> {
	let to = crate::transactions::transfer_account(data, bill.payee.as_ref())
		.filter(|_| bill.amount.posted() <= Money::ZERO);
	Ok(match to {
		Some(loan) if veritas_rules::is_loan(data, linked, &loan, today)? => Some(loan),
		_ => None,
	})
}

/// Rule 11: the same two accounts, kept on the paying side.
fn split_off(offer: &SplitOffer, bill: &Bill, principal: Option<CategoryId>) -> Bill {
	Bill {
		account: Some(offer.from.clone()),
		payee: Some(offer.loan_payee.clone()),
		amount: bill.amount.negated(),
		category: principal,
		..bill.clone()
	}
}

const STAND_IN: &str = "principal-stand-in";

/// Any paydown envelope divides the payment the same way.
fn with_stand_in(data: &BudgetData) -> BudgetData {
	let mut data = data.clone();
	let id = CategoryId::new(STAND_IN);
	if let Some(like) = data
		.categories
		.values()
		.find(|category| !category.is_income)
		.cloned()
	{
		data.categories.insert(
			id.clone(),
			Category {
				id: id.clone(),
				hidden: false,
				tombstone: false,
				..like
			},
		);
	}
	data.category_mapping.insert(id.clone(), id.clone());
	data.category_meta.insert(
		id,
		CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: None,
			archived_on: None,
		},
	);
	data
}

fn split_preview(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	bill: &Bill,
	today: CivilDate,
) -> Result<Option<SplitPreview>, CoreError> {
	let Some(offer) = veritas_rules::split_offer(data, linked, id, today)? else {
		return Ok(None);
	};
	let trial = with_stand_in(data);
	let after = split_off(&offer, bill, Some(CategoryId::new(STAND_IN)));
	let rows = match crate::bills::edit_bill_from(&trial, id, &after, NextDate::Keep, today) {
		Ok(rows) => rows,
		Err(CoreError::Invalid(_)) => Vec::new(),
		Err(error) => return Err(error),
	};
	let whole = magnitude(bill.amount.posted());
	if rows.is_empty() {
		return Ok(Some(SplitPreview {
			whole,
			next: None,
			asks: false,
		}));
	}
	let after = crate::writes::applied(&trial, &rows);
	let next = veritas_rules::next_split(&after, &LinkedRows::new(&after), id, today)?;
	Ok(Some(SplitPreview {
		whole,
		asks: next.as_ref().is_some_and(|next| next.asks),
		next: next.and_then(|NextSplit { parts, .. }| {
			let (interest, escrow, principal) = parts?;
			Some(NextParts {
				interest,
				escrow,
				principal,
			})
		}),
	}))
}

/// Rules 2 to 12: the rows a Save writes for the bill, with what files it.
pub fn save(
	data: &BudgetData,
	new_id: &ScheduleId,
	editing: Editing<'_>,
	today: CivilDate,
) -> Result<Saved, CoreError> {
	let linked = LinkedRows::new(data);
	let stored = stored(data, &linked, editing.id, today)?;
	let Some(parties) = editing.parties else {
		let bill = editing.bill.clone();
		return Ok(Saved {
			rows: match editing.id {
				Some(id) => crate::bills::edit_bill(data, id, &bill, today)?,
				None => crate::bills::create_bill(data, new_id, &bill, today)?,
			},
			bill,
			filed_as: editing.filed_as,
		});
	};
	let filed = editing
		.filed_as
		.or(stored.as_ref().map(|stored| stored.filing))
		.unwrap_or(Filing::Bill);
	let parties = Parties {
		happens: parties.filed(filed),
		..parties.clone()
	};
	let before = stored
		.as_ref()
		.map(|stored| (&stored.bill, stored.bill.parties(filed, data)));
	let before = before.as_ref().map(|(bill, parties)| (*bill, parties));
	let Placed {
		mut bill,
		mut next_date,
		..
	} = parties.place(editing.bill.clone(), before, data)?;
	let Some(id) = editing.id else {
		return Ok(Saved {
			rows: crate::bills::create_bill(data, new_id, &bill, today)?,
			bill,
			filed_as: Some(filed),
		});
	};
	if editing.splits_interest {
		let offer = veritas_rules::split_offer(data, &linked, id, today)?
			.filter(|_| before.is_some_and(|(_, before)| *before == parties))
			.ok_or_else(|| CoreError::Invalid(SPLIT_GONE.to_owned()))?;
		let principal = editing.bill.category.clone();
		crate::loans::check_principal(data, principal.as_ref())?;
		bill = split_off(&offer, &bill, principal);
		next_date = NextDate::Keep;
	}
	let rows = crate::bills::edit_bill_from(data, id, &bill, next_date, today)?;
	let route = bill.route(data);
	let filed_as = match editing.filed_as {
		Some(filed) => Some(filed),
		None => {
			let default =
				default_filing(data, &route, |account| linked.balance_on(account, today))?;
			let kept = data
				.schedule_meta
				.get(id)
				.and_then(|meta| meta.filed_as)
				.filter(|kept| allowed(route.direction).contains(kept));
			(kept.unwrap_or(default) != filed).then_some(filed)
		}
	};
	Ok(Saved {
		rows,
		bill,
		filed_as,
	})
}
