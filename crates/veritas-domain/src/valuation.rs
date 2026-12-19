//! docs/finance/valuations.md: the values a person states for an asset, and
//! the adjustment rows derived from them (VAL-3). A derived row exists in no
//! transactions table of the native store. It is materialized into the
//! budget held in memory, so reports classify it like any row (VAL-4.1), and
//! into an Actual export as the transaction it exports to (VAL-11.2).

use std::collections::BTreeMap;

use chrono::Months;

use crate::{
	AccountId, AccountKind, AccountLabel, BudgetData, CivilDate, CoreError, Money, SplitRole,
	Transaction, TransactionId, ValuationId,
};

/// The note of every exported value-update row (VAL-11.2). ASCII, never
/// localized, and deliberately not Actual's reconciliation text.
pub const VALUE_UPDATE_NOTE: &str = "Veritas value update";

/// VAL-3.9: a value-update row is derived from its valuation, never typed.
pub const VALUE_UPDATE_IS_DERIVED: &str =
	"This row is a value update. Change the account's value instead.";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ValuationSource {
	Manual,
	Statement,
	Import,
}

impl ValuationSource {
	pub fn stored(self) -> &'static str {
		match self {
			ValuationSource::Manual => "manual",
			ValuationSource::Statement => "statement",
			ValuationSource::Import => "import",
		}
	}

	pub fn from_stored(text: &str) -> Option<ValuationSource> {
		match text {
			"manual" => Some(ValuationSource::Manual),
			"statement" => Some(ValuationSource::Statement),
			"import" => Some(ValuationSource::Import),
			_ => None,
		}
	}
}

/// VAL-12.1: how often an asset's value is due for an update.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum ValuationCadence {
	#[default]
	Off,
	Monthly,
	Quarterly,
	Yearly,
}

impl ValuationCadence {
	pub const ALL: [ValuationCadence; 4] = [
		ValuationCadence::Off,
		ValuationCadence::Monthly,
		ValuationCadence::Quarterly,
		ValuationCadence::Yearly,
	];

	pub fn stored(self) -> &'static str {
		match self {
			ValuationCadence::Off => "off",
			ValuationCadence::Monthly => "monthly",
			ValuationCadence::Quarterly => "quarterly",
			ValuationCadence::Yearly => "yearly",
		}
	}

	pub fn from_stored(text: &str) -> Option<ValuationCadence> {
		ValuationCadence::ALL
			.into_iter()
			.find(|cadence| cadence.stored() == text)
	}

	pub fn months(self) -> Option<u32> {
		match self {
			ValuationCadence::Off => None,
			ValuationCadence::Monthly => Some(1),
			ValuationCadence::Quarterly => Some(3),
			ValuationCadence::Yearly => Some(12),
		}
	}

	/// VAL-12.3: the default for an account made from the setup picker with
	/// this label. Every other way of making an account starts `Off`.
	pub fn for_label(label: AccountLabel) -> ValuationCadence {
		match label {
			AccountLabel::Brokerage => ValuationCadence::Monthly,
			AccountLabel::Retirement => ValuationCadence::Quarterly,
			AccountLabel::House | AccountLabel::Vehicle | AccountLabel::OtherAsset => {
				ValuationCadence::Yearly
			}
			_ => ValuationCadence::Off,
		}
	}
}

/// One stated value (VAL-1): what the account is worth at the end of `date`.
#[derive(Clone, Debug, PartialEq)]
pub struct AssetValuation {
	pub id: ValuationId,
	pub account: AccountId,
	pub date: CivilDate,
	pub value: Money,
	pub source: ValuationSource,
	pub note: Option<String>,
	/// VAL-11.4: an Actual import replaced the value with the file's balance.
	pub needs_review: bool,
	/// The value Veritas had before that import, for the audit line.
	pub previous_value: Option<Money>,
	/// VAL-11.5: how many times its exported row id was released.
	pub release: u32,
	/// Unix milliseconds. The exported row's `sort_order`, so two exports
	/// write the same row.
	pub created_at: i64,
}

/// The id of a valuation's exported row (VAL-11.2, VAL-11.5): the
/// valuation's own id until it is released, then a UUIDv4-shaped id hashed
/// from the valuation id and the release number. A valuation recovered from
/// a file's row (VAL-11.3) takes that row's id as its own, so its row keeps
/// its id on the next export.
pub fn exported_id(valuation: &ValuationId, release: u32) -> TransactionId {
	if release == 0 {
		return TransactionId::new(valuation.as_str());
	}
	let digest = crate::sha256(format!("veritas-value-update\0{valuation}\0{release}").as_bytes());
	let mut bytes = [0u8; 16];
	bytes.copy_from_slice(&digest[..16]);
	bytes[6] = (bytes[6] & 0x0f) | 0x40;
	bytes[8] = (bytes[8] & 0x3f) | 0x80;
	let hex: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
	TransactionId::new(format!(
		"{}-{}-{}-{}-{}",
		&hex[0..8],
		&hex[8..12],
		&hex[12..16],
		&hex[16..20],
		&hex[20..32]
	))
}

/// Whether an account's valuations take effect: it exists, is off budget
/// and has kind Asset (VAL-2.1, VAL-2.2). A tombstoned account still counts
/// (VAL-2.6). Valuations on any other account are kept and not applied
/// (VAL-11.6).
pub fn applies_to(data: &BudgetData, account: &AccountId) -> bool {
	data.accounts.get(account).is_some_and(|row| row.off_budget)
		&& data.account_meta.get(account).and_then(|meta| meta.kind) == Some(AccountKind::Asset)
}

/// The account's valuations, oldest first.
pub fn valuations_of<'a>(data: &'a BudgetData, account: &AccountId) -> Vec<&'a AssetValuation> {
	let mut found: Vec<&AssetValuation> = data
		.asset_valuations
		.values()
		.filter(|valuation| &valuation.account == account)
		.collect();
	found.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
	found
}

/// One valuation's derived row and the pieces of VAL-8.3.
#[derive(Clone, Debug, PartialEq)]
pub struct DerivedRow {
	pub valuation: ValuationId,
	pub account: AccountId,
	pub date: CivilDate,
	/// `A_i`.
	pub amount: Money,
	/// `B_i`: the balance at the end of the date without this row.
	pub balance_before: Money,
	/// `M_i`: transfer rows since the previous valuation.
	pub moved: Money,
	/// `N_i`: every other real row since the previous valuation.
	pub other: Money,
	/// VAL-4.2: no real row is dated on or before it, so it is a starting
	/// balance (E3), not a change in value.
	pub opening: bool,
	pub id: TransactionId,
	pub sort_order: f64,
}

/// A real row (VAL-1) of a valued account, as the derivation reads it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RealRow {
	pub date: CivilDate,
	pub amount: Money,
	pub transfer: bool,
}

/// Actual's live, non-parent rows (`v_transactions_internal_alive` with
/// `is_parent = 0`), skipping rows derived from valuations.
fn is_real_row(data: &BudgetData, transaction: &Transaction) -> bool {
	if transaction.tombstone || data.value_updates.contains_key(&transaction.id) {
		return false;
	}
	match &transaction.split {
		SplitRole::None => true,
		SplitRole::Parent => false,
		SplitRole::Child { parent } => data
			.transactions
			.get(parent)
			.is_some_and(|parent| !parent.tombstone),
	}
}

/// CLS-1: a row whose payee, through the payee mapping, is a transfer payee.
fn is_transfer(data: &BudgetData, transaction: &Transaction) -> bool {
	transaction
		.payee
		.as_ref()
		.and_then(|payee| data.resolve_payee(payee))
		.and_then(|payee| data.payees.get(payee))
		.is_some_and(|payee| payee.transfer_account.is_some())
}

/// The real rows of each account in `accounts`, oldest first.
pub fn real_rows(data: &BudgetData, accounts: &[&AccountId]) -> BTreeMap<AccountId, Vec<RealRow>> {
	let mut rows: BTreeMap<AccountId, Vec<RealRow>> = accounts
		.iter()
		.map(|account| ((*account).clone(), Vec::new()))
		.collect();
	for transaction in data.transactions.values() {
		let Some(list) = rows.get_mut(&transaction.account) else {
			continue;
		};
		if !is_real_row(data, transaction) {
			continue;
		}
		list.push(RealRow {
			date: transaction.date,
			amount: transaction.amount,
			transfer: is_transfer(data, transaction),
		});
	}
	for list in rows.values_mut() {
		list.sort_by_key(|row| row.date);
	}
	rows
}

/// VAL-3.1 over one account's real rows (oldest first) and valuations
/// (oldest first). Every sum is checked (VAL-16 VT-28).
pub fn derive_rows(
	rows: &[RealRow],
	valuations: &[&AssetValuation],
) -> Result<Vec<DerivedRow>, CoreError> {
	let mut derived = Vec::with_capacity(valuations.len());
	let mut next = 0;
	let mut balance = Money::ZERO;
	for (index, valuation) in valuations.iter().enumerate() {
		let mut moved = Money::ZERO;
		let mut other = Money::ZERO;
		let first_row = next;
		while let Some(row) = rows.get(next).filter(|row| row.date <= valuation.date) {
			balance = balance.checked_add(row.amount)?;
			if row.transfer {
				moved = moved.checked_add(row.amount)?;
			} else {
				other = other.checked_add(row.amount)?;
			}
			next += 1;
		}
		let opening = index == 0 && first_row == next;
		let amount = valuation.value.checked_sub(balance)?;
		derived.push(DerivedRow {
			valuation: valuation.id.clone(),
			account: valuation.account.clone(),
			date: valuation.date,
			amount,
			balance_before: balance,
			moved,
			other,
			opening,
			id: exported_id(&valuation.id, valuation.release),
			sort_order: valuation.created_at as f64,
		});
		balance = valuation.value;
	}
	Ok(derived)
}

/// Every applied valuation's derived row, by account and date.
pub fn derive(data: &BudgetData) -> Result<Vec<DerivedRow>, CoreError> {
	let mut by_account: BTreeMap<&AccountId, Vec<&AssetValuation>> = BTreeMap::new();
	for valuation in data.asset_valuations.values() {
		if applies_to(data, &valuation.account) {
			by_account
				.entry(&valuation.account)
				.or_default()
				.push(valuation);
		}
	}
	if by_account.is_empty() {
		return Ok(Vec::new());
	}
	let accounts: Vec<&AccountId> = by_account.keys().copied().collect();
	let rows = real_rows(data, &accounts);
	let mut derived = Vec::new();
	for (account, mut valuations) in by_account {
		valuations.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
		let empty = Vec::new();
		let account_rows = rows.get(account).unwrap_or(&empty);
		derived.extend(derive_rows(account_rows, &valuations)?);
	}
	Ok(derived)
}

/// The transaction a derived row is materialized as (VAL-11.2).
pub fn derived_transaction(row: &DerivedRow) -> Transaction {
	Transaction {
		id: row.id.clone(),
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		payee: None,
		imported_payee: None,
		category: None,
		notes: Some(VALUE_UPDATE_NOTE.to_owned()),
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: row.opening,
		sort_order: row.sort_order,
		tombstone: false,
		split_error: None,
	}
}

/// The derived rows a budget should hold in memory, worked out without
/// touching it, so a command whose result can't be derived (an overflow)
/// is refused before it commits.
#[derive(Debug)]
pub struct ValueUpdates {
	rows: BTreeMap<TransactionId, (ValuationId, Transaction)>,
}

impl ValueUpdates {
	/// VAL-3.7: a zero adjustment has no row.
	pub fn plan(data: &BudgetData) -> Result<ValueUpdates, CoreError> {
		let mut rows = BTreeMap::new();
		for row in derive(data)? {
			if row.amount == Money::ZERO {
				continue;
			}
			let clashes = data.transactions.contains_key(&row.id)
				&& !data.value_updates.contains_key(&row.id);
			if clashes {
				return Err(CoreError::Internal(format!(
					"the value update {} has the id of a transaction",
					row.id
				)));
			}
			rows.insert(
				row.id.clone(),
				(row.valuation.clone(), derived_transaction(&row)),
			);
		}
		Ok(ValueUpdates { rows })
	}

	/// Replaces the derived rows `data` holds with these. Returns the ids of
	/// rows that appeared, went or changed.
	pub fn apply(self, data: &mut BudgetData) -> Vec<TransactionId> {
		let mut changed = Vec::new();
		let old: Vec<TransactionId> = data.value_updates.keys().cloned().collect();
		for id in old {
			if !self.rows.contains_key(&id) {
				data.transactions.remove(&id);
				data.value_updates.remove(&id);
				changed.push(id);
			}
		}
		for (id, (valuation, transaction)) in self.rows {
			if data.transactions.get(&id) != Some(&transaction) {
				changed.push(id.clone());
				data.transactions.insert(id.clone(), transaction);
			}
			data.value_updates.insert(id, valuation);
		}
		changed.sort();
		changed
	}
}

/// The budget with every derived row materialized as the transaction it
/// exports to (D85 section 3, VAL-11.2).
pub fn materialize(mut data: BudgetData) -> Result<BudgetData, CoreError> {
	ValueUpdates::plan(&data)?.apply(&mut data);
	Ok(data)
}

/// The budget without its derived rows, as the native store holds it.
pub fn dematerialize(mut data: BudgetData) -> BudgetData {
	for id in std::mem::take(&mut data.value_updates).into_keys() {
		data.transactions.remove(&id);
	}
	data
}

/// VAL-12.1's anchor on `on`: the later of the latest valuation's date and
/// the latest starting-balance row's date, counting only those dated on or
/// before `on`.
pub fn anchor(data: &BudgetData, account: &AccountId, on: CivilDate) -> Option<CivilDate> {
	let valued = valuations_of(data, account)
		.into_iter()
		.filter(|valuation| valuation.date <= on)
		.map(|valuation| valuation.date)
		.next_back();
	let started = data
		.transactions
		.values()
		.filter(|row| {
			&row.account == account
				&& row.starting_balance
				&& row.date <= on
				&& is_real_row(data, row)
		})
		.map(|row| row.date)
		.max();
	valued.max(started)
}

/// VAL-12.1: the anchor plus the cadence's months, the day clamped to the
/// month's last day.
pub fn due_date(anchor: CivilDate, cadence: ValuationCadence) -> Option<CivilDate> {
	let months = cadence.months()?;
	anchor
		.naive()
		.checked_add_months(Months::new(months))
		.map(CivilDate::from)
}

/// The account's balance at the end of `on`, derived rows included.
pub fn balance_on(
	data: &BudgetData,
	account: &AccountId,
	on: CivilDate,
) -> Result<Money, CoreError> {
	Money::checked_sum(
		data.transactions
			.values()
			.filter(|row| &row.account == account && row.date <= on)
			.filter(|row| data.value_updates.contains_key(&row.id) || is_real_row(data, row))
			.map(|row| row.amount),
	)
}

/// VAL-2.1: whether an account may take a valuation at all, by ST-9.1's
/// placement: off budget, and kind Asset, or kind unset with no loan details
/// and a balance of 0 or more today. `data` must hold the derived rows.
pub fn eligible(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let Some(row) = data.accounts.get(account) else {
		return Ok(false);
	};
	if !row.off_budget {
		return Ok(false);
	}
	let meta = data.account_meta.get(account);
	Ok(match meta.and_then(|meta| meta.kind) {
		Some(AccountKind::Asset) => true,
		Some(AccountKind::Liability) => false,
		None => {
			let loan = meta.is_some_and(|meta| {
				meta.loan_rate_bps.is_some() || meta.loan_payment.is_some() || meta.lender.is_some()
			});
			!loan && !balance_on(data, account, today)?.is_negative()
		}
	})
}

/// VAL-12.1: whether the account is past its update date today. Being
/// overdue changes no number (VAL-12.5). `data` must hold the derived rows.
pub fn is_overdue(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let Some(row) = data.accounts.get(account) else {
		return Ok(false);
	};
	if row.closed || row.tombstone {
		return Ok(false);
	}
	let cadence = data
		.account_meta
		.get(account)
		.map(|meta| meta.valuation_cadence)
		.unwrap_or_default();
	if cadence == ValuationCadence::Off || !eligible(data, account, today)? {
		return Ok(false);
	}
	if valuations_of(data, account)
		.into_iter()
		.rfind(|valuation| valuation.date <= today)
		.is_some_and(|latest| latest.value == Money::ZERO)
	{
		return Ok(false);
	}
	let Some(due) = anchor(data, account, today).and_then(|anchor| due_date(anchor, cadence))
	else {
		return Ok(false);
	};
	Ok(today > due)
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	use super::*;

	fn date(text: &str) -> CivilDate {
		CivilDate::from(chrono::NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap())
	}

	fn valuation(id: &str, on: &str, value: i64) -> AssetValuation {
		AssetValuation {
			id: ValuationId::new(id),
			account: AccountId::new("brk"),
			date: date(on),
			value: Money::from_minor(value),
			source: ValuationSource::Manual,
			note: None,
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: 0,
		}
	}

	fn row(on: &str, amount: i64, transfer: bool) -> RealRow {
		RealRow {
			date: date(on),
			amount: Money::from_minor(amount),
			transfer,
		}
	}

	/// VAL-15's Master: opening 1000000, R1 +20000, v1 1050000, R3 -40000, v2 1000000.
	#[test]
	fn the_master_example_derives_its_two_adjustments() {
		let rows = [
			row("2026-12-31", 1_000_000, false),
			row("2027-01-12", 20_000, true),
			row("2027-02-15", -40_000, true),
		];
		let v1 = valuation("v1", "2027-01-31", 1_050_000);
		let v2 = valuation("v2", "2027-02-28", 1_000_000);
		let derived = derive_rows(&rows, &[&v1, &v2]).unwrap();
		assert_eq!(derived[0].amount, Money::from_minor(30_000));
		assert_eq!(derived[0].balance_before, Money::from_minor(1_020_000));
		assert_eq!(derived[0].moved, Money::from_minor(20_000));
		assert_eq!(derived[0].other, Money::from_minor(1_000_000));
		assert!(!derived[0].opening);
		assert_eq!(derived[1].amount, Money::from_minor(-10_000));
		assert_eq!(derived[1].moved, Money::from_minor(-40_000));
		assert_eq!(derived[1].other, Money::ZERO);
	}

	#[test]
	fn a_first_value_on_an_account_with_no_rows_is_an_opening_value() {
		let house = valuation("h", "2027-03-01", 30_000_000);
		let derived = derive_rows(&[], &[&house]).unwrap();
		assert!(derived[0].opening);
		assert_eq!(derived[0].amount, Money::from_minor(30_000_000));
	}

	#[test]
	fn a_sum_that_overflows_is_an_error() {
		let rows = [
			row("2027-01-01", i64::MAX, false),
			row("2027-01-02", 1, false),
		];
		let v = valuation("v", "2027-01-03", 0);
		assert!(matches!(
			derive_rows(&rows, &[&v]),
			Err(CoreError::Overflow)
		));
		let low = valuation("v", "2027-01-03", i64::MIN);
		let up = [row("2027-01-01", 1, false)];
		assert!(matches!(
			derive_rows(&up, &[&low]),
			Err(CoreError::Overflow)
		));
	}

	#[test]
	fn exported_ids_are_the_valuation_id_until_released_then_a_stable_uuid() {
		let id = ValuationId::new("2f1c5a0e-1d7c-4b8e-9a51-6f0c2a7d9e11");
		assert_eq!(exported_id(&id, 0).as_str(), id.as_str());
		let first = exported_id(&id, 1);
		assert_eq!(first, exported_id(&id, 1));
		assert_ne!(first, exported_id(&id, 2));
		let text = first.as_str();
		assert_eq!(text.len(), 36);
		assert_eq!(&text[14..15], "4");
		assert!(matches!(&text[19..20], "8" | "9" | "a" | "b"));
	}

	/// V-9: month-end clamp, quarterly, and leap-day yearly.
	#[test]
	fn due_dates_add_whole_months_and_clamp_the_day() {
		assert_eq!(
			due_date(date("2027-01-31"), ValuationCadence::Monthly),
			Some(date("2027-02-28"))
		);
		assert_eq!(
			due_date(date("2027-01-31"), ValuationCadence::Quarterly),
			Some(date("2027-04-30"))
		);
		assert_eq!(
			due_date(date("2028-02-29"), ValuationCadence::Yearly),
			Some(date("2029-02-28"))
		);
		assert_eq!(due_date(date("2028-02-29"), ValuationCadence::Off), None);
	}

	#[test]
	fn cadence_defaults_follow_the_label() {
		assert_eq!(
			ValuationCadence::for_label(AccountLabel::Brokerage),
			ValuationCadence::Monthly
		);
		assert_eq!(
			ValuationCadence::for_label(AccountLabel::Retirement),
			ValuationCadence::Quarterly
		);
		for label in [
			AccountLabel::House,
			AccountLabel::Vehicle,
			AccountLabel::OtherAsset,
		] {
			assert_eq!(ValuationCadence::for_label(label), ValuationCadence::Yearly);
		}
		assert_eq!(
			ValuationCadence::for_label(AccountLabel::Mortgage),
			ValuationCadence::Off
		);
	}
}
