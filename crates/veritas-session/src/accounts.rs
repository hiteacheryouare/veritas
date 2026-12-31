//! Accounts and account groups as Actual keeps them (R-ACC-1,
//! docs/actual-format.md §4.6, §4.8, §4.9).

use veritas_domain::{
	Account, AccountGroup, AccountGroupId, AccountId, BudgetData, CategoryId, CivilDate, CoreError,
	Money, NewAccount, Note, Row, SplitRole,
};

use crate::categories::shove;
use crate::transactions::{self, Draft, alive};

const SORT_INCREMENT: f64 = 16384.0;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Balances {
	pub cleared: Money,
	pub uncleared: Money,
	pub total: Money,
}

/// Cleared, uncleared and total over live rows, split parents left out, as
/// Actual's balance queries count them (accounts/app.ts:142-170).
pub fn balances(data: &BudgetData, account: &AccountId) -> Result<Balances, CoreError> {
	let mut balances = Balances::default();
	for row in data.transactions.values() {
		if &row.account != account || row.split == SplitRole::Parent || !alive(data, row) {
			continue;
		}
		balances.total = balances.total.checked_add(row.amount)?;
		if row.cleared {
			balances.cleared = balances.cleared.checked_add(row.amount)?;
		} else {
			balances.uncleared = balances.uncleared.checked_add(row.amount)?;
		}
	}
	Ok(balances)
}

/// Every account's balances in one pass over the rows, for lists that need
/// them all; each entry equals [`balances`] for its account.
pub fn all_balances(
	data: &BudgetData,
) -> Result<std::collections::HashMap<&AccountId, Balances>, CoreError> {
	let mut all: std::collections::HashMap<&AccountId, Balances> = std::collections::HashMap::new();
	for row in data.transactions.values() {
		if row.split == SplitRole::Parent || !alive(data, row) {
			continue;
		}
		let balances = all.entry(&row.account).or_default();
		balances.total = balances.total.checked_add(row.amount)?;
		if row.cleared {
			balances.cleared = balances.cleared.checked_add(row.amount)?;
		} else {
			balances.uncleared = balances.uncleared.checked_add(row.amount)?;
		}
	}
	Ok(all)
}

pub(crate) fn live_account<'a>(
	data: &'a BudgetData,
	id: &AccountId,
) -> Result<&'a Account, CoreError> {
	data.accounts
		.get(id)
		.filter(|account| !account.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "account",
			id: id.to_string(),
		})
}

/// Actual's `validateAccountName`: trimmed, not blank, and not the name of
/// another open account.
fn account_name(
	data: &BudgetData,
	text: &str,
	except: Option<&AccountId>,
) -> Result<String, CoreError> {
	let name = text.trim();
	if name.is_empty() {
		return Err(CoreError::Invalid(
			"Enter a name for the account.".to_owned(),
		));
	}
	let taken = data.accounts.values().any(|other| {
		!other.tombstone && !other.closed && Some(&other.id) != except && other.name == name
	});
	if taken {
		return Err(CoreError::Invalid(
			"Another account already has that name. Choose a different one.".to_owned(),
		));
	}
	Ok(name.to_owned())
}

/// `createAccount` (§4.8): the account at the end of its on- or off-budget
/// list, its transfer payee, and a starting-balance row for a non-zero balance.
pub fn create_account(
	data: &BudgetData,
	new: &NewAccount,
	today: CivilDate,
	now_ms: f64,
) -> Result<(Vec<Row>, AccountId), CoreError> {
	let name = account_name(data, &new.name, None)?;
	let new = NewAccount {
		name,
		loan: loan_terms_for(new)?,
		..new.clone()
	};
	let rows = veritas_actual::plan_new_account(data, &new, today, now_ms)?;
	let id = rows
		.iter()
		.find_map(|row| match row {
			Row::Account(account) => Some(account.id.clone()),
			_ => None,
		})
		.ok_or_else(|| CoreError::Internal("a new account had no account row".to_owned()))?;
	Ok((rows, id))
}

/// [`create_account`] for one whose interest is on from the start.
pub fn create_with_rate(
	data: &BudgetData,
	new: &NewAccount,
	rate: &crate::interest::RateEntry,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let (mut rows, id) = create_account(data, new, today, now_ms)?;
	let added = crate::writes::applied(data, &rows);
	rows.extend(crate::interest::start_savings(&added, &id, rate, today)?);
	Ok(rows)
}

/// A new account's loan terms, checked. Only a loan kind, which lands in
/// the sidebar's Loans group, takes them (R-DEBT-1).
pub fn loan_terms_for(new: &NewAccount) -> Result<Option<veritas_domain::LoanTerms>, CoreError> {
	let Some(terms) = &new.loan else {
		return Ok(None);
	};
	if !new.kind.is_loan() {
		return Err(CoreError::Invalid("Only a loan has loan terms.".to_owned()));
	}
	crate::loans::checked_terms(terms).map(Some)
}

/// Mirrors Actual's `validateAccountName`: trimmed, not blank, and not the
/// name of another open account. Only `accounts.name` changes; transfer
/// payees take their name from the account
/// (desktop-client/src/components/util/accountValidation.ts:4-22,
/// docs/actual-format.md, account rename). A gift or transit card's name
/// holds no card number (docs/finance/wallet.md WAL-6.6).
pub fn rename_account(
	data: &BudgetData,
	id: &AccountId,
	name: &str,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	let name = name.trim();
	if name.is_empty() {
		return Err(CoreError::Invalid(
			"Enter a name for the account.".to_owned(),
		));
	}
	if data.stored_value_card(id).is_some() {
		crate::wallet::check_name(name)?;
	}
	let taken = data
		.accounts
		.values()
		.any(|other| !other.tombstone && other.id != *id && other.name == name);
	if taken {
		return Err(CoreError::Invalid(
			"Another account already has that name. Choose a different one.".to_owned(),
		));
	}
	Ok(vec![Row::Account(Account {
		name: name.to_owned(),
		..account.clone()
	})])
}

/// Moves an account before `before`, or to the end, among the accounts it is
/// listed with: closed ones, or open ones on the same side of the budget
/// (db/index.ts:766-800).
pub fn move_account(
	data: &BudgetData,
	id: &AccountId,
	before: Option<&AccountId>,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	let mut peers: Vec<(AccountId, f64)> = data
		.accounts
		.values()
		.filter(|other| !other.tombstone && other.id != *id)
		.filter(|other| {
			if account.closed {
				other.closed
			} else {
				!other.closed && other.off_budget == account.off_budget
			}
		})
		.map(|other| (other.id.clone(), other.sort_order))
		.collect();
	peers.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));
	let (shoved, order) = shove(&peers, before);
	let mut rows = Vec::new();
	for (other, order) in shoved {
		if let Some(other) = data.accounts.get(other) {
			rows.push(Row::Account(Account {
				sort_order: order,
				..other.clone()
			}));
		}
	}
	rows.push(Row::Account(Account {
		sort_order: order,
		..account.clone()
	}));
	Ok(rows)
}

/// Actual's API writes the flag and nothing else: no category or transaction
/// changes (§4.2, "An account flipping between on and off budget").
pub fn set_off_budget(
	data: &BudgetData,
	id: &AccountId,
	off_budget: bool,
	interest_category: Option<&CategoryId>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	crate::wallet::refuse_card(data, id, crate::wallet::STAYS_ON_BUDGET)?;
	if !off_budget && crate::valuations::has_valuations(data, id) {
		return Err(CoreError::Invalid(
			crate::valuations::KEEP_OFF_BUDGET.to_owned(),
		));
	}
	if account.off_budget != off_budget {
		crate::interest::refuse_waiting(data, id, today)?;
	}
	let mut rows = vec![Row::Account(Account {
		off_budget,
		..account.clone()
	})];
	if account.off_budget && !off_budget {
		rows.extend(crate::interest::moved_on_budget(
			data,
			id,
			interest_category,
		)?);
	}
	Ok(rows)
}

pub fn set_account_group(
	data: &BudgetData,
	id: &AccountId,
	group: Option<&AccountGroupId>,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	if let Some(group) = group {
		live_group(data, group)?;
	}
	Ok(vec![Row::Account(Account {
		group: group.cloned(),
		..account.clone()
	})])
}

/// Notes on an account live in `notes` as `account-<id>`. Blank text
/// removes the note.
pub fn set_account_note(
	data: &BudgetData,
	id: &AccountId,
	text: &str,
) -> Result<Vec<Row>, CoreError> {
	live_account(data, id)?;
	let text = text.trim();
	Ok(vec![Row::Note(Note {
		id: note_id(id),
		text: (!text.is_empty()).then(|| text.to_owned()),
	})])
}

pub fn note_id(id: &AccountId) -> String {
	format!("account-{id}")
}

fn live_group<'a>(
	data: &'a BudgetData,
	id: &AccountGroupId,
) -> Result<&'a AccountGroup, CoreError> {
	data.account_groups
		.get(id)
		.filter(|group| !group.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "account group",
			id: id.to_string(),
		})
}

fn group_name(text: &str) -> Result<String, CoreError> {
	let name = text.trim();
	if name.is_empty() {
		return Err(CoreError::Invalid("Enter a name for the group.".to_owned()));
	}
	Ok(name.to_owned())
}

/// A new group goes at `max(live sort_order) + 16384` (db/index.ts:819-823).
pub fn create_account_group(
	data: &BudgetData,
	name: &str,
) -> Result<(Vec<Row>, AccountGroupId), CoreError> {
	let name = group_name(name)?;
	let last = data
		.account_groups
		.values()
		.filter(|group| !group.tombstone)
		.map(|group| group.sort_order)
		.fold(0.0, f64::max);
	let id = AccountGroupId::new(veritas_actual::new_id());
	Ok((
		vec![Row::AccountGroup(AccountGroup {
			id: id.clone(),
			name,
			sort_order: last + SORT_INCREMENT,
			tombstone: false,
		})],
		id,
	))
}

pub fn rename_account_group(
	data: &BudgetData,
	id: &AccountGroupId,
	name: &str,
) -> Result<Vec<Row>, CoreError> {
	let group = live_group(data, id)?;
	Ok(vec![Row::AccountGroup(AccountGroup {
		name: group_name(name)?,
		..group.clone()
	})])
}

pub fn move_account_group(
	data: &BudgetData,
	id: &AccountGroupId,
	before: Option<&AccountGroupId>,
) -> Result<Vec<Row>, CoreError> {
	let group = live_group(data, id)?;
	let mut peers: Vec<(AccountGroupId, f64)> = data
		.account_groups
		.values()
		.filter(|other| !other.tombstone && other.id != *id)
		.map(|other| (other.id.clone(), other.sort_order))
		.collect();
	peers.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));
	let (shoved, order) = shove(&peers, before);
	let mut rows = Vec::new();
	for (other, order) in shoved {
		if let Some(other) = data.account_groups.get(other) {
			rows.push(Row::AccountGroup(AccountGroup {
				sort_order: order,
				..other.clone()
			}));
		}
	}
	rows.push(Row::AccountGroup(AccountGroup {
		sort_order: order,
		..group.clone()
	}));
	Ok(rows)
}

/// Tombstones the group; its accounts leave it.
pub fn delete_account_group(data: &BudgetData, id: &AccountGroupId) -> Result<Vec<Row>, CoreError> {
	let group = live_group(data, id)?;
	let mut rows: Vec<Row> = data
		.accounts
		.values()
		.filter(|account| account.group.as_ref() == Some(id))
		.map(|account| {
			Row::Account(Account {
				group: None,
				..account.clone()
			})
		})
		.collect();
	rows.push(Row::AccountGroup(AccountGroup {
		tombstone: true,
		..group.clone()
	}));
	Ok(rows)
}

/// `account-close` without `forced` (§4.9). An account with no live rows is
/// deleted instead. Otherwise it is closed, and a non-zero balance moves to
/// `transfer_to` as a "Closing account" transfer, with `category` on this
/// side when the money leaves the budget.
pub fn close_account(
	data: &BudgetData,
	id: &AccountId,
	transfer_to: Option<&AccountId>,
	category: Option<&CategoryId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	if let Some(card) = data.stored_value_card(id) {
		return crate::wallet::put_away(data, &card.id, today);
	}
	if account.closed {
		return Err(CoreError::Invalid(
			"This account is already closed.".to_owned(),
		));
	}
	let has_rows = data
		.transactions
		.values()
		.any(|row| &row.account == id && alive(data, row));
	if !has_rows {
		let mut rows = vec![Row::Account(Account {
			tombstone: true,
			..account.clone()
		})];
		rows.extend(crate::wallet::without_faces(data, id));
		return Ok(rows);
	}
	crate::interest::refuse_waiting(data, id, today)?;
	if crate::valuations::needs_closing_value(data, id)? {
		return Err(CoreError::Invalid(
			crate::valuations::CLOSING_VALUE.to_owned(),
		));
	}
	let closed = Account {
		closed: true,
		..account.clone()
	};
	let mut rows = vec![Row::Account(closed)];
	let balance = balances(data, id)?.total;
	if balance == Money::ZERO {
		return Ok(rows);
	}
	let Some(to) = transfer_to else {
		return Err(CoreError::Invalid(
			"This account still has money in it. Choose an account to move it to.".to_owned(),
		));
	};
	if to == id {
		return Err(CoreError::Invalid(
			"Choose a different account to move the balance to.".to_owned(),
		));
	}
	live_account(data, to)?;
	let payee = transactions::transfer_payee(data, to).ok_or_else(|| CoreError::NotFound {
		entity: "transfer payee",
		id: to.to_string(),
	})?;
	let with_closed = crate::writes::applied(data, &rows);
	let draft = Draft {
		id: None,
		account: id.clone(),
		date: today,
		amount: balance.checked_neg()?,
		payee: Some(payee),
		category: category.cloned(),
		notes: Some("Closing account".to_owned()),
		cleared: true,
		splits: Vec::new(),
	};
	let added = transactions::insert(&with_closed, &draft, None, now_ms)?;
	rows.extend(added.rows);
	Ok(rows)
}

/// [`close_account`] after the bank's last interest arrived (INT-6.7). The
/// balance that moves has it.
pub fn close_with_interest(
	data: &BudgetData,
	id: &AccountId,
	interest: Money,
	transfer_to: Option<&AccountId>,
	category: Option<&CategoryId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = crate::interest::final_interest(data, id, interest, today, now_ms)?;
	let earned = crate::writes::applied(data, &rows);
	rows.extend(close_account(
		&earned,
		id,
		transfer_to,
		category,
		today,
		now_ms,
	)?);
	Ok(rows)
}

/// Reopening writes only `closed = 0` (accounts/app.ts:708-710).
pub fn reopen_account(data: &BudgetData, id: &AccountId) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	if let Some(card) = data.stored_value_card(id) {
		return crate::wallet::bring_back(data, &card.id);
	}
	if !account.closed {
		return Err(CoreError::Invalid("This account isn't closed.".to_owned()));
	}
	Ok(vec![Row::Account(Account {
		closed: false,
		..account.clone()
	})])
}
