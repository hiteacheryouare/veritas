//! The typical deposit: what one pay period usually lands in the account,
//! net take-home pay as the bank shows it, never gross (docs/finance/forecasting.md
//! FC-2). A Veritas-only `veritas_meta` setting; nothing reads it yet.

use veritas_domain::{AccountId, BudgetData, CoreError, Money, Row, Setting, SettingKey};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DepositCadence {
	Weekly,
	EveryTwoWeeks,
	TwiceMonthly,
	Monthly,
	Varies,
}

impl DepositCadence {
	pub const ALL: [DepositCadence; 5] = [
		DepositCadence::Weekly,
		DepositCadence::EveryTwoWeeks,
		DepositCadence::TwiceMonthly,
		DepositCadence::Monthly,
		DepositCadence::Varies,
	];

	pub fn id(self) -> &'static str {
		match self {
			DepositCadence::Weekly => "weekly",
			DepositCadence::EveryTwoWeeks => "every_two_weeks",
			DepositCadence::TwiceMonthly => "twice_monthly",
			DepositCadence::Monthly => "monthly",
			DepositCadence::Varies => "varies",
		}
	}

	pub fn parse(id: &str) -> Option<DepositCadence> {
		DepositCadence::ALL
			.into_iter()
			.find(|cadence| cadence.id() == id)
	}
}

/// A deposit amount above zero, in minor units.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TypicalDeposit {
	amount: Money,
	cadence: DepositCadence,
	account: Option<AccountId>,
}

impl TypicalDeposit {
	pub fn new(
		amount: Money,
		cadence: DepositCadence,
		account: Option<AccountId>,
	) -> Result<TypicalDeposit, CoreError> {
		if amount <= Money::ZERO {
			return Err(CoreError::Invalid(
				"A typical deposit has to be more than zero.".to_owned(),
			));
		}
		Ok(TypicalDeposit {
			amount,
			cadence,
			account,
		})
	}

	pub fn amount(&self) -> Money {
		self.amount
	}

	pub fn cadence(&self) -> DepositCadence {
		self.cadence
	}

	pub fn account(&self) -> Option<&AccountId> {
		self.account.as_ref()
	}

	/// `{"amount":240000,"cadence":"every_two_weeks","account_id":"…"}`, with
	/// `account_id` left out when there is none.
	pub fn encode(&self) -> String {
		let account = self
			.account
			.as_ref()
			.and_then(|id| serde_json::to_string(id.as_str()).ok())
			.map(|id| format!(",\"account_id\":{id}"))
			.unwrap_or_default();
		format!(
			"{{\"amount\":{},\"cadence\":\"{}\"{account}}}",
			self.amount.minor(),
			self.cadence.id()
		)
	}

	/// `None` for text that isn't this shape: not JSON, a missing or
	/// non-integer amount, an amount of zero or less, an unknown cadence.
	pub fn decode(text: &str) -> Option<TypicalDeposit> {
		let value: serde_json::Value = serde_json::from_str(text).ok()?;
		let object = value.as_object()?;
		let amount = object.get("amount")?.as_i64()?;
		let cadence = DepositCadence::parse(object.get("cadence")?.as_str()?)?;
		let account = match object.get("account_id") {
			None | Some(serde_json::Value::Null) => None,
			Some(id) => Some(AccountId::new(id.as_str()?)),
		};
		TypicalDeposit::new(Money::from_minor(amount), cadence, account).ok()
	}
}

/// The stored typical deposit. A row Veritas can't read is ignored.
pub fn typical_deposit(data: &BudgetData) -> Option<TypicalDeposit> {
	data.settings
		.get(&SettingKey::TypicalDeposit)
		.and_then(|text| TypicalDeposit::decode(text))
}

/// `None` clears it. An account has to be a live, open one. Setting what is
/// already stored writes nothing.
pub fn set_typical_deposit(
	data: &BudgetData,
	deposit: Option<TypicalDeposit>,
) -> Result<Vec<Row>, CoreError> {
	if let Some(id) = deposit.as_ref().and_then(TypicalDeposit::account) {
		let account = data
			.accounts
			.get(id)
			.filter(|account| !account.tombstone)
			.ok_or_else(|| CoreError::NotFound {
				entity: "account",
				id: id.to_string(),
			})?;
		if account.closed {
			return Err(CoreError::Invalid("That account is closed.".to_owned()));
		}
	}
	let unchanged = match &deposit {
		Some(_) => typical_deposit(data) == deposit,
		None => !data.settings.contains_key(&SettingKey::TypicalDeposit),
	};
	if unchanged {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Setting(Setting {
		key: SettingKey::TypicalDeposit,
		value: deposit.as_ref().map(TypicalDeposit::encode),
	})])
}

#[cfg(test)]
mod tests {
	use veritas_domain::{Account, BudgetType};

	use super::*;

	fn account(id: &str, closed: bool, tombstone: bool) -> Account {
		Account {
			id: AccountId::new(id),
			name: id.to_owned(),
			off_budget: false,
			closed,
			group: None,
			sort_order: 1.0,
			tombstone,
			last_reconciled: None,
		}
	}

	fn data() -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for account in [
			account("checking", false, false),
			account("old", true, false),
			account("gone", false, true),
		] {
			data.accounts.insert(account.id.clone(), account);
		}
		data
	}

	fn deposit(minor: i64, account: Option<&str>) -> TypicalDeposit {
		TypicalDeposit::new(
			Money::from_minor(minor),
			DepositCadence::EveryTwoWeeks,
			account.map(AccountId::new),
		)
		.unwrap()
	}

	fn stored(data: &mut BudgetData, rows: Vec<Row>) {
		for row in rows {
			let Row::Setting(Setting { key, value }) = row else {
				panic!("a setting row was expected");
			};
			match value {
				Some(value) => data.settings.insert(key, value),
				None => data.settings.remove(&key),
			};
		}
	}

	#[test]
	fn the_value_is_json_with_cents_a_snake_case_cadence_and_an_optional_account() {
		assert_eq!(
			deposit(240_000, Some("checking")).encode(),
			r#"{"amount":240000,"cadence":"every_two_weeks","account_id":"checking"}"#
		);
		assert_eq!(
			deposit(240_000, None).encode(),
			r#"{"amount":240000,"cadence":"every_two_weeks"}"#
		);
		for cadence in DepositCadence::ALL {
			let original = TypicalDeposit::new(Money::from_minor(1), cadence, None).unwrap();
			assert_eq!(TypicalDeposit::decode(&original.encode()), Some(original));
		}
		let quoted = deposit(5, Some("a\"b\\c"));
		assert_eq!(TypicalDeposit::decode(&quoted.encode()), Some(quoted));
	}

	#[test]
	fn an_amount_of_zero_or_less_is_invalid() {
		for minor in [0, -1, i64::MIN] {
			assert!(matches!(
				TypicalDeposit::new(Money::from_minor(minor), DepositCadence::Monthly, None),
				Err(CoreError::Invalid(_))
			));
		}
	}

	#[test]
	fn a_stored_value_veritas_cannot_read_is_ignored() {
		for text in [
			"",
			"not json",
			"[]",
			"null",
			r#"{"cadence":"monthly"}"#,
			r#"{"amount":"100","cadence":"monthly"}"#,
			r#"{"amount":1.5,"cadence":"monthly"}"#,
			r#"{"amount":0,"cadence":"monthly"}"#,
			r#"{"amount":-100,"cadence":"monthly"}"#,
			r#"{"amount":100}"#,
			r#"{"amount":100,"cadence":"fortnightly"}"#,
			r#"{"amount":100,"cadence":"monthly","account_id":7}"#,
		] {
			let mut data = data();
			data.settings
				.insert(SettingKey::TypicalDeposit, text.to_owned());
			assert_eq!(typical_deposit(&data), None, "{text:?}");
		}
	}

	#[test]
	fn a_set_deposit_reads_back_and_the_same_value_again_writes_nothing() {
		let mut data = data();
		let wanted = deposit(240_000, Some("checking"));
		let rows = set_typical_deposit(&data, Some(wanted.clone())).unwrap();
		assert_eq!(rows.len(), 1);
		stored(&mut data, rows);
		assert_eq!(typical_deposit(&data), Some(wanted.clone()));
		assert!(set_typical_deposit(&data, Some(wanted)).unwrap().is_empty());
		assert_eq!(
			set_typical_deposit(&data, Some(deposit(250_000, Some("checking"))))
				.unwrap()
				.len(),
			1
		);
	}

	#[test]
	fn a_value_written_with_other_spacing_counts_as_the_same_deposit() {
		let mut data = data();
		data.settings.insert(
			SettingKey::TypicalDeposit,
			r#"{ "cadence": "every_two_weeks", "amount": 240000 }"#.to_owned(),
		);
		assert!(
			set_typical_deposit(&data, Some(deposit(240_000, None)))
				.unwrap()
				.is_empty()
		);
	}

	#[test]
	fn clearing_deletes_the_row_and_clearing_nothing_writes_nothing() {
		let mut data = data();
		assert!(set_typical_deposit(&data, None).unwrap().is_empty());
		let rows = set_typical_deposit(&data, Some(deposit(100, None))).unwrap();
		stored(&mut data, rows);
		let rows = set_typical_deposit(&data, None).unwrap();
		assert_eq!(
			rows,
			vec![Row::Setting(Setting {
				key: SettingKey::TypicalDeposit,
				value: None
			})]
		);
		stored(&mut data, rows);
		assert_eq!(typical_deposit(&data), None);
	}

	#[test]
	fn clearing_replaces_a_row_that_cannot_be_read() {
		let mut data = data();
		data.settings
			.insert(SettingKey::TypicalDeposit, "junk".to_owned());
		assert_eq!(set_typical_deposit(&data, None).unwrap().len(), 1);
	}

	#[test]
	fn an_account_that_does_not_exist_or_is_deleted_or_closed_is_refused() {
		let data = data();
		assert!(set_typical_deposit(&data, Some(deposit(100, Some("checking")))).is_ok());
		assert!(matches!(
			set_typical_deposit(&data, Some(deposit(100, Some("nope")))),
			Err(CoreError::NotFound { .. })
		));
		assert!(matches!(
			set_typical_deposit(&data, Some(deposit(100, Some("gone")))),
			Err(CoreError::NotFound { .. })
		));
		assert!(matches!(
			set_typical_deposit(&data, Some(deposit(100, Some("old")))),
			Err(CoreError::Invalid(_))
		));
	}
}
