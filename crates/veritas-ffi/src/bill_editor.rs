//! v91, docs/finance/bills.md BL-9. The bill editor: who the money goes to,
//! which account it comes from, and the rows that show it.

use veritas_domain::{AccountId, BudgetData, CivilDate, CoreError, Filing, PayeeId, ScheduleId};
use veritas_rules::{EnvelopeChoice, Happens, Parties, Party};
use veritas_session::bill_editor::{self, Editing, NextParts, SplitPreview};

use crate::FfiError;
use crate::bill_tools::BillLoan;
use crate::bills::{BillDraft, BillFiling, bill};
use crate::budget::civil_date;
use crate::session::Session;

/// Rule 7. It names the rows: `paySomeone` is Pay (`to`) and From (`from`),
/// `getPaid` is From and Into, and `moveMoney` is From and To. A bill or a
/// paycheck is never `moveMoney`, even between two accounts.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum BillHappens {
	PaySomeone,
	GetPaid,
	MoveMoney,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum BillParty {
	/// Someone who isn't one of the budget's accounts. An account's transfer
	/// payee is read as the account.
	Payee {
		payee_id: String,
	},
	Account {
		account_id: String,
	},
}

/// Where the money leaves and where it goes. A draft that has them needs no
/// sign on its amount, and its `payeeId` and `accountId` are ignored.
#[derive(Debug, Clone, PartialEq, Eq, Hash, uniffi::Record)]
pub struct BillParties {
	pub happens: BillHappens,
	pub from: Option<BillParty>,
	pub to: Option<BillParty>,
	/// Rule 11: Save also splits off the interest, with the draft's
	/// `categoryId` as the principal's envelope.
	#[uniffi(default = false)]
	pub splits_interest: bool,
}

/// Which envelopes the editor lists (rules 4, 7 and 9).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillEnvelopes {
	/// No row: this side of the money has no envelope. A stored one is kept.
	Hidden,
	All,
	/// All but income envelopes.
	NoIncome,
}

/// The editor's rows for a draft as it stands.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillForm {
	/// Where it is filed: the draft's `filedAs`, or where the bill is now.
	pub filing: BillFiling,
	/// What Type offers: what the direction allows, and `filing`.
	pub filings: Vec<BillFiling>,
	pub parties: BillParties,
	pub envelopes: BillEnvelopes,
	/// Rule 8: the stored envelope is for money going another way, so the
	/// editor clears it and asks again.
	pub drops_envelope: bool,
	/// The bill's own account takes the money, so its amount is stored above 0.
	pub receives: bool,
	/// LN-2: the loan it pays, when the paying account keeps the bill.
	pub loan: Option<BillLoan>,
	/// What a post adds: the amount, or the middle of a range. A magnitude.
	pub adds: i64,
	/// Split Off the Interest, when it is offered (rule 10).
	pub split: Option<BillSplitOffer>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillSplitOffer {
	/// All of the payment, which comes off the loan's balance today. 0 until
	/// an amount is entered.
	pub whole: i64,
	/// The next payment's parts. `nil` when nothing says what they are.
	pub next: Option<BillNextSplit>,
	/// The next payment won't add itself: Mark Paid asks for its interest.
	pub asks: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct BillNextSplit {
	pub interest: i64,
	pub escrow: i64,
	pub principal: i64,
}

impl From<BillHappens> for Happens {
	fn from(happens: BillHappens) -> Self {
		match happens {
			BillHappens::PaySomeone => Self::PaySomeone,
			BillHappens::GetPaid => Self::GetPaid,
			BillHappens::MoveMoney => Self::MoveMoney,
		}
	}
}

impl From<Happens> for BillHappens {
	fn from(happens: Happens) -> Self {
		match happens {
			Happens::PaySomeone => Self::PaySomeone,
			Happens::GetPaid => Self::GetPaid,
			Happens::MoveMoney => Self::MoveMoney,
		}
	}
}

impl From<&BillParty> for Party {
	fn from(party: &BillParty) -> Self {
		match party {
			BillParty::Payee { payee_id } => Self::Payee(PayeeId::new(payee_id.as_str())),
			BillParty::Account { account_id } => Self::Account(AccountId::new(account_id.as_str())),
		}
	}
}

impl From<&Party> for BillParty {
	fn from(party: &Party) -> Self {
		match party {
			Party::Payee(payee) => Self::Payee {
				payee_id: payee.to_string(),
			},
			Party::Account(account) => Self::Account {
				account_id: account.to_string(),
			},
		}
	}
}

impl From<&BillParties> for Parties {
	fn from(parties: &BillParties) -> Self {
		Parties {
			happens: parties.happens.into(),
			from: parties.from.as_ref().map(Into::into),
			to: parties.to.as_ref().map(Into::into),
		}
	}
}

fn shown(parties: &Parties, splits_interest: bool) -> BillParties {
	BillParties {
		happens: parties.happens.into(),
		from: parties.from.as_ref().map(Into::into),
		to: parties.to.as_ref().map(Into::into),
		splits_interest,
	}
}

fn offer(split: &SplitPreview) -> BillSplitOffer {
	BillSplitOffer {
		whole: split.whole.minor(),
		next: split.next.map(
			|NextParts {
			     interest,
			     escrow,
			     principal,
			 }| BillNextSplit {
				interest: interest.minor(),
				escrow: escrow.minor(),
				principal: principal.minor(),
			},
		),
		asks: split.asks,
	}
}

fn form(
	data: &BudgetData,
	id: Option<&ScheduleId>,
	draft: &BillDraft,
	today: CivilDate,
) -> Result<BillForm, CoreError> {
	let parties = draft.parties.as_ref();
	let core = parties.map(Into::into);
	let form = bill_editor::form(
		data,
		Editing {
			id,
			bill: &bill(draft)?,
			parties: core.as_ref(),
			filed_as: draft.filed_as.map(Into::into),
			splits_interest: false,
		},
		today,
	)?;
	let splits = parties.is_some_and(|parties| parties.splits_interest) && form.split.is_some();
	let loan = match form.loan {
		Some(loan) => Some(crate::bill_tools::bill_loan(data, id, &loan, today)?),
		None => None,
	};
	Ok(BillForm {
		filing: form.filing.into(),
		filings: form.filings.into_iter().map(Into::into).collect(),
		parties: shown(&form.parties, splits),
		envelopes: match form.envelopes {
			EnvelopeChoice::Hidden => BillEnvelopes::Hidden,
			EnvelopeChoice::All => BillEnvelopes::All,
			EnvelopeChoice::NoIncome => BillEnvelopes::NoIncome,
		},
		drops_envelope: form.drops_envelope,
		receives: form.receives,
		loan,
		adds: form.adds.minor(),
		split: form.split.as_ref().map(offer),
	})
}

/// What `createBill` and `editBill` save: the bill itself, then the rest of
/// what its editor holds.
pub(crate) fn save(
	data: &BudgetData,
	id: Option<&ScheduleId>,
	new_id: &ScheduleId,
	draft: &BillDraft,
	today: CivilDate,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let parties = draft.parties.as_ref();
	let core = parties.map(Into::into);
	let saved = bill_editor::save(
		data,
		new_id,
		Editing {
			id,
			bill: &bill(draft)?,
			parties: core.as_ref(),
			filed_as: draft.filed_as.map(Filing::from),
			splits_interest: parties.is_some_and(|parties| parties.splits_interest),
		},
		today,
	)?;
	crate::bills::with_editor_rows(data, id.unwrap_or(new_id), saved, draft, today)
}

/// Rule 8: `parties` after the person picks another choice under What
/// happens. The account that is there stays, and the other row empties.
#[uniffi::export]
pub fn switch_bill(parties: BillParties, to: BillHappens) -> BillParties {
	shown(&Parties::from(&parties).switched(to.into()), false)
}

#[uniffi::export]
impl Session {
	/// v91, BL-9. The editor's rows for `bill` as it stands. `bill_id` is
	/// `nil` for a new one. A draft with no `parties` gets those of its
	/// account, payee and sign. Rows can still be empty. Writes nothing.
	pub fn bill_form(
		&self,
		bill_id: Option<String>,
		bill: BillDraft,
		today: String,
	) -> Result<BillForm, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			let id = bill_id.map(ScheduleId::new);
			form(session.data()?, id.as_ref(), &bill, today)
		})
	}
}
