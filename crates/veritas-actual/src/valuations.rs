//! docs/finance/valuations.md VAL-11.3 to VAL-11.6: turning an Actual file's
//! value-update rows back into valuations on import.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountKind, AssetValuation, BudgetData, CivilDate, CoreError, Money, SplitRole,
	Transaction, TransactionId, VALUE_UPDATE_NOTE, ValuationId, ValuationSource, applies_to,
	eligible, exported_id,
};

/// The live transaction that is `valuation`'s value-update row in a file as
/// the Actual reader reads it (VAL-11.3).
pub(crate) fn value_update_row<'a>(
	data: &'a BudgetData,
	valuation: &AssetValuation,
) -> Option<&'a Transaction> {
	data.transactions
		.get(&exported_id(&valuation.id, valuation.release))
		.filter(|row| {
			!row.tombstone
				&& row.split == SplitRole::None
				&& row.account == valuation.account
				&& row.date == valuation.date
		})
}

/// VAL-11.3's fallback for a file whose side table is gone: a row with the
/// marker note, no payee, no category and no transfer, in an eligible
/// account, the first on its date.
fn recover_from_rows(data: &mut BudgetData, today: CivilDate) -> Result<(), CoreError> {
	let mut taken: BTreeSet<(AccountId, CivilDate)> = BTreeSet::new();
	let mut eligibility: BTreeMap<AccountId, bool> = BTreeMap::new();
	let mut recovered = Vec::new();
	for row in data.transactions.values() {
		let marked = !row.tombstone
			&& row.notes.as_deref() == Some(VALUE_UPDATE_NOTE)
			&& row.payee.is_none()
			&& row.category.is_none()
			&& row.transfer.is_none()
			&& row.split == SplitRole::None;
		if !marked || taken.contains(&(row.account.clone(), row.date)) {
			continue;
		}
		let ok = match eligibility.get(&row.account) {
			Some(ok) => *ok,
			None => {
				let ok = eligible(data, &row.account, today)?;
				eligibility.insert(row.account.clone(), ok);
				ok
			}
		};
		if !ok {
			continue;
		}
		taken.insert((row.account.clone(), row.date));
		recovered.push(AssetValuation {
			id: ValuationId::new(row.id.as_str()),
			account: row.account.clone(),
			date: row.date,
			value: Money::ZERO,
			source: ValuationSource::Import,
			note: None,
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: row.sort_order as i64,
		});
	}
	for valuation in recovered {
		data.asset_valuations
			.insert(valuation.id.clone(), valuation);
	}
	Ok(())
}

/// VAL-11.3: an eligible account whose kind is unset gets kind Asset when its
/// balance today is 0 or more. Returns whether its valuations apply.
fn settle_kind(
	data: &mut BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	if applies_to(data, account) {
		return Ok(true);
	}
	let unset = data
		.account_meta
		.get(account)
		.is_none_or(|meta| meta.kind.is_none());
	if !unset || !eligible(data, account, today)? {
		return Ok(false);
	}
	data.account_meta.entry(account.clone()).or_default().kind = Some(AccountKind::Asset);
	Ok(true)
}

/// The account's balance at the end of each date in `dates` (ascending),
/// from every live, non-parent row the file holds, value-update rows
/// included.
fn file_balances(
	data: &BudgetData,
	account: &AccountId,
	dates: &[CivilDate],
) -> Result<Vec<Money>, CoreError> {
	let mut rows: Vec<(CivilDate, Money)> = data
		.transactions
		.values()
		.filter(|row| &row.account == account && !row.tombstone)
		.filter(|row| match &row.split {
			SplitRole::None => true,
			SplitRole::Parent => false,
			SplitRole::Child { parent } => data
				.transactions
				.get(parent)
				.is_some_and(|parent| !parent.tombstone),
		})
		.map(|row| (row.date, row.amount))
		.collect();
	rows.sort_by_key(|(date, _)| *date);
	let mut balances = Vec::with_capacity(dates.len());
	let mut balance = Money::ZERO;
	let mut next = 0;
	for date in dates {
		while let Some((_, amount)) = rows.get(next).filter(|(on, _)| on <= date) {
			balance = balance.checked_add(*amount)?;
			next += 1;
		}
		balances.push(balance);
	}
	Ok(balances)
}

/// Brings a budget the Actual reader read (value-update rows as ordinary
/// transactions, valuations from `veritas_asset_valuation`) to the native
/// form: each recognized value-update row is removed, since it is derived
/// again from its valuation, and the file's balance sets each value
/// (VAL-11.4). `side_table` is whether the file had the table at all.
pub fn recognize_valuations(
	data: &mut BudgetData,
	side_table: bool,
	today: CivilDate,
) -> Result<(), CoreError> {
	if !side_table {
		recover_from_rows(data, today)?;
	}
	let accounts: BTreeSet<AccountId> = data
		.asset_valuations
		.values()
		.map(|valuation| valuation.account.clone())
		.collect();
	let mut applied = BTreeSet::new();
	for account in accounts {
		if settle_kind(data, &account, today)? {
			applied.insert(account);
		}
	}

	let mut recognized: BTreeSet<TransactionId> = BTreeSet::new();
	let ids: Vec<ValuationId> = data.asset_valuations.keys().cloned().collect();
	for id in &ids {
		let valuation = &data.asset_valuations[id];
		let row = value_update_row(data, valuation)
			.filter(|_| applied.contains(&valuation.account))
			.map(|row| row.id.clone());
		if let Some(row) = row {
			recognized.insert(row);
			continue;
		}
		let mut release = valuation.release;
		while data.transactions.contains_key(&exported_id(id, release)) {
			release = release.checked_add(1).ok_or(CoreError::Overflow)?;
		}
		if let Some(valuation) = data.asset_valuations.get_mut(id) {
			valuation.release = release;
		}
	}

	for account in &applied {
		let mut mine: Vec<(CivilDate, ValuationId)> = data
			.asset_valuations
			.values()
			.filter(|valuation| &valuation.account == account)
			.map(|valuation| (valuation.date, valuation.id.clone()))
			.collect();
		mine.sort();
		let dates: Vec<CivilDate> = mine.iter().map(|(date, _)| *date).collect();
		let balances = file_balances(data, account, &dates)?;
		for ((_, id), balance) in mine.iter().zip(balances) {
			let Some(valuation) = data.asset_valuations.get_mut(id) else {
				continue;
			};
			let recovered = !side_table && valuation.source == ValuationSource::Import;
			if !recovered && valuation.value != balance {
				valuation.needs_review = true;
				valuation.previous_value = Some(valuation.value);
			}
			if balance.is_negative() {
				valuation.needs_review = true;
			}
			valuation.value = balance;
		}
	}

	for id in recognized {
		data.transactions.remove(&id);
	}
	Ok(())
}

/// A live row carrying the marker note that is no valuation's value-update
/// row (VAL-11.5, VAL-11.6). In the native form every recognized row is
/// derived, so this is any live row with the note.
pub(crate) fn unrecognized_marker_rows(data: &BudgetData) -> Vec<&TransactionId> {
	let rows: BTreeSet<&TransactionId> = data
		.asset_valuations
		.values()
		.filter_map(|valuation| value_update_row(data, valuation))
		.map(|row| &row.id)
		.collect();
	data.transactions
		.values()
		.filter(|row| {
			!row.tombstone
				&& row.notes.as_deref() == Some(VALUE_UPDATE_NOTE)
				&& !data.value_updates.contains_key(&row.id)
				&& !rows.contains(&row.id)
		})
		.map(|row| &row.id)
		.collect()
}
