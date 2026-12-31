//! docs/finance/to-budget.md TB-12: the offer that follows a gross paycheck
//! and the command that takes it up. The shell asks the read after it saves
//! a new split and computes nothing itself.

use veritas_domain::{BudgetData, CategoryId, CoreError, Money, Row, TransactionId};
use veritas_engine::{
	BudgetEditor, EnvelopeSheet, Paycheck, WithholdingPlan, gross_split_paycheck,
};

use crate::session::Session;
use crate::{FfiError, Month};

/// One envelope of the offer (TB-12.10).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WithholdingRow {
	pub category_id: String,
	pub name: String,
	pub hidden: bool,
	/// What Assign writes to the envelope.
	pub amount: i64,
	/// What the offer wanted to cover and could not.
	pub short_by: i64,
}

/// v57, TB-12. What assigning a gross paycheck's withholding would do now.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WithholdingOffer {
	/// The To Budget month of the paycheck's date.
	pub month: Month,
	pub rows: Vec<WithholdingRow>,
	pub total: i64,
	/// Rows with an amount above 0.
	pub envelopes: u32,
	pub to_budget_after: i64,
	/// TB-2.7: the CLS-12.20 notice's wording goes on the same sheet.
	pub requires_confirm: bool,
}

struct Planned<'a> {
	paycheck: Paycheck,
	plan: WithholdingPlan,
	editor: BudgetEditor<'a>,
}

impl Planned<'_> {
	fn total(&self) -> Result<Money, CoreError> {
		self.plan.plan.total()
	}
}

/// The plan for `transaction`, or `None` when it isn't a gross-split
/// paycheck. A month the sheet doesn't hold plans nothing, because the
/// command couldn't write there.
fn plan<'a>(
	data: &'a BudgetData,
	sheet: &'a EnvelopeSheet,
	transaction: &str,
) -> Result<Option<Planned<'a>>, CoreError> {
	let Some(paycheck) = gross_split_paycheck(data, &TransactionId::new(transaction))? else {
		return Ok(None);
	};
	let editor = BudgetEditor::new(data, sheet);
	let plan = if sheet.months().contains(&paycheck.month) {
		editor.assign_withholding(paycheck.month, &paycheck)?
	} else {
		WithholdingPlan::default()
	};
	Ok(Some(Planned {
		paycheck,
		plan,
		editor,
	}))
}

pub(crate) fn offer(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	transaction: &str,
) -> Result<Option<WithholdingOffer>, CoreError> {
	let Some(planned) = plan(data, sheet, transaction)? else {
		return Ok(None);
	};
	let total = planned.total()?;
	if total == Money::ZERO {
		return Ok(None);
	}
	let name = |id: &CategoryId| {
		data.categories
			.get(id)
			.map(|c| c.name.clone())
			.unwrap_or_default()
	};
	let rows: Vec<_> = planned
		.plan
		.rows
		.iter()
		.map(|row| WithholdingRow {
			category_id: row.category.to_string(),
			name: name(&row.category),
			hidden: row.hidden,
			amount: row.amount.minor(),
			short_by: row.short_by.minor(),
		})
		.collect();
	let month = planned.paycheck.month;
	Ok(Some(WithholdingOffer {
		month: month.into(),
		envelopes: u32::try_from(planned.plan.plan.fills.len()).unwrap_or(u32::MAX),
		to_budget_after: planned
			.editor
			.to_budget(month)
			.checked_sub(total.minor())
			.ok_or(CoreError::Overflow)?,
		total: total.minor(),
		requires_confirm: veritas_session::amount_scale::old_scale_counts(data).is_some(),
		rows,
	}))
}

/// The command's rows. It re-plans from the sheet and takes nothing from the
/// read (TB-12.7).
pub(crate) fn assign(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	transaction: &str,
) -> Result<Vec<Row>, CoreError> {
	let id = TransactionId::new(transaction);
	if data.transactions.get(&id).is_none_or(|t| t.tombstone) {
		return Err(CoreError::NotFound {
			entity: "transaction",
			id: transaction.to_owned(),
		});
	}
	let Some(planned) = plan(data, sheet, transaction)? else {
		return Err(CoreError::Invalid("not a gross-split paycheck".to_owned()));
	};
	if planned.total()? == Money::ZERO {
		return Err(CoreError::Invalid(
			"There's nothing to assign right now.".to_owned(),
		));
	}
	Ok(veritas_session::writes::rows(
		data,
		&planned.plan.plan.writes,
	))
}

#[uniffi::export]
impl Session {
	/// v57, docs/finance/to-budget.md TB-12.10: what assigning the withholding
	/// of paycheck `transaction_id` would do, or `nil` when there is nothing to
	/// offer (TB-12.1). The shell asks after it saves a new split from the
	/// register. `today` is the local civil date, `YYYY-MM-DD`. Writes nothing.
	pub fn withholding_offer(
		&self,
		transaction_id: String,
		today: String,
	) -> Result<Option<WithholdingOffer>, FfiError> {
		self.core.call(|session| {
			let today = crate::budget::civil_date(&today)?;
			session.with_sheet(today, |data, sheet| offer(data, sheet, &transaction_id))
		})
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

	use std::collections::BTreeMap;

	use veritas_domain::{CategoryId, SettingKey, YearMonth};

	use super::*;
	use crate::accounts::{SplitLineDraft, TransactionDraft};
	use crate::commands::Command;
	use crate::money::CategoryKind;
	use crate::session::Core;
	use crate::test_support::Scratch;
	use crate::{NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle};

	const TODAY: &str = "2026-11-15";
	const NOVEMBER: Month = Month {
		year: 2026,
		month: 11,
	};
	const DECEMBER: Month = Month {
		year: 2026,
		month: 12,
	};
	const ENVELOPES: [&str; 6] = ["Federal", "State", "FICA", "Retirement", "HSA", "Health"];
	/// C-16 (CLS-10): children of the 400000 gross paycheck.
	const C16: [(&str, i64); 6] = [
		("Federal", 50_000),
		("State", 20_000),
		("FICA", 30_600),
		("Retirement", 40_000),
		("HSA", 10_000),
		("Health", 15_000),
	];

	struct World {
		_scratch: Scratch,
		core: Core<crate::session::NativeStore>,
		account: String,
		salary: String,
		other: String,
		ids: BTreeMap<&'static str, String>,
	}

	impl World {
		/// The six withholding envelopes in Budget screen order, an income
		/// category, an "Other" envelope and one checking account.
		fn new() -> Self {
			let scratch = Scratch::new("withholding");
			let options = NewBudgetOptions {
				retirement_401k: false,
				hsa: false,
				accounts: vec![NewAccount {
					name: "Checking".to_owned(),
					kind: NewAccountKind::Checking,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				}],
			};
			let format = NumberFormat {
				currency: Some("USD".to_owned()),
				style: NumberStyle::CommaDot,
				hide_decimals: false,
				symbol_first: None,
				symbol_space: None,
			};
			let core = Core::<crate::session::NativeStore>::create_budget(
				"Pay",
				&scratch.budget(),
				&format,
				&options,
				TODAY,
				&veritas_session::CancelToken::default(),
			)
			.unwrap();
			core.pin_today(TODAY).unwrap();
			let created = |change: crate::Change| change.entities[0].id.clone().unwrap();
			let group = created(
				core.perform(Command::CreateCategoryGroup {
					name: "Pay".to_owned(),
				})
				.unwrap(),
			);
			let mut ids = BTreeMap::new();
			for name in ENVELOPES.iter().rev().chain(["Other"].iter()) {
				let id = created(
					core.perform(Command::CreateCategory {
						group_id: group.clone(),
						name: (*name).to_owned(),
					})
					.unwrap(),
				);
				ids.insert(*name, id);
			}
			for name in ["Retirement", "HSA"] {
				core.perform(Command::SetCategoryKind {
					category_id: ids[name].clone(),
					kind: CategoryKind::Savings,
				})
				.unwrap();
			}
			let data = core.call(|session| Ok(session.data()?.clone())).unwrap();
			let salary = data
				.categories
				.values()
				.find(|c| c.is_income && !c.tombstone)
				.unwrap()
				.id
				.to_string();
			let account = data.accounts.keys().next().unwrap().to_string();
			let other = ids.remove("Other").unwrap();
			World {
				_scratch: scratch,
				core,
				account,
				salary,
				other,
				ids,
			}
		}

		fn data(&self) -> BudgetData {
			self.core
				.call(|session| Ok(session.data()?.clone()))
				.unwrap()
		}

		fn plain(&self, id: &str, date: &str, amount: i64, category: &str) {
			self.core
				.perform(Command::AddTransaction {
					transaction: TransactionDraft {
						id: Some(id.to_owned()),
						account_id: self.account.clone(),
						date: date.to_owned(),
						amount,
						payee_id: None,
						payee_name: None,
						category_id: Some(category.to_owned()),
						notes: None,
						cleared: false,
						splits: Vec::new(),
					},
				})
				.unwrap();
		}

		/// A gross paycheck added the way the register adds a split: `gross`
		/// to income and each of `children` out of its envelope, the deposit
		/// being what is left.
		fn paycheck(&self, id: &str, date: &str, gross: i64, children: &[(&str, i64)]) -> String {
			let line = |category: &str, amount: i64| SplitLineDraft {
				id: None,
				amount,
				payee_id: None,
				payee_name: None,
				category_id: Some(category.to_owned()),
				notes: None,
			};
			let mut splits = vec![line(&self.salary, gross)];
			splits.extend(
				children
					.iter()
					.map(|(name, amount)| line(&self.envelope(name), -amount)),
			);
			let deposit = gross - children.iter().map(|(_, amount)| amount).sum::<i64>();
			self.core
				.perform(Command::AddTransaction {
					transaction: TransactionDraft {
						id: Some(id.to_owned()),
						account_id: self.account.clone(),
						date: date.to_owned(),
						amount: deposit,
						payee_id: None,
						payee_name: Some("Employer".to_owned()),
						category_id: None,
						notes: None,
						cleared: false,
						splits,
					},
				})
				.unwrap();
			id.to_owned()
		}

		fn envelope(&self, name: &str) -> String {
			self.ids
				.get(name)
				.cloned()
				.unwrap_or_else(|| self.other.clone())
		}

		fn budget(&self, month: Month, name: &str, amount: i64) {
			self.core
				.perform(Command::SetBudget {
					month,
					category_id: self.envelope(name),
					amount,
				})
				.unwrap();
		}

		fn read<T>(&self, read: impl FnOnce(&BudgetData, &EnvelopeSheet) -> T) -> T {
			self.core
				.call(|session| {
					session.with_sheet(crate::budget::civil_date(TODAY)?, |data, sheet| {
						Ok(read(data, sheet))
					})
				})
				.unwrap()
		}

		fn to_budget(&self, month: Month) -> i64 {
			let month = crate::budget::year_month(month).unwrap();
			self.read(|_, sheet| sheet.summary(month).unwrap().to_budget.minor())
		}

		fn available(&self, month: Month, name: &str) -> i64 {
			let month = crate::budget::year_month(month).unwrap();
			let id = CategoryId::new(self.envelope(name));
			self.read(|_, sheet| sheet.category(month, &id).unwrap().balance.minor())
		}

		fn budgeted(&self, month: Month, name: &str) -> i64 {
			let key = (
				crate::budget::year_month(month).unwrap(),
				CategoryId::new(self.envelope(name)),
			);
			self.data()
				.budget_cells
				.get(&key)
				.map_or(0, |cell| cell.budgeted.minor())
		}

		fn offer(&self, id: &str) -> Option<WithholdingOffer> {
			self.read(|data, sheet| offer(data, sheet, id).unwrap())
		}

		fn assign(&self, id: &str) -> Result<crate::Change, crate::FfiError> {
			self.core.perform(Command::AssignWithholding {
				transaction_id: id.to_owned(),
			})
		}

		fn undo_title(&self) -> Option<&'static str> {
			self.core
				.call(|session| Ok(session.undo_name().map(veritas_session::UndoName::title)))
				.unwrap()
		}

		fn note(&self, month: &str) -> Option<String> {
			self.data()
				.notes
				.get(&format!("budget-{month}"))
				.cloned()
				.flatten()
		}
	}

	/// Every non-zero budget cell; undo writes back 0 where a row was absent.
	fn budgeted_cells(data: &BudgetData) -> BTreeMap<(YearMonth, CategoryId), i64> {
		data.budget_cells
			.iter()
			.filter(|(_, cell)| cell.budgeted != Money::ZERO)
			.map(|(key, cell)| (key.clone(), cell.budgeted.minor()))
			.collect()
	}

	fn amounts(offer: &WithholdingOffer) -> Vec<(String, i64)> {
		offer
			.rows
			.iter()
			.map(|row| (row.name.clone(), row.amount))
			.collect()
	}

	fn named(rows: &[(&str, i64)]) -> Vec<(String, i64)> {
		rows.iter().map(|(n, a)| ((*n).to_owned(), *a)).collect()
	}

	#[test]
	fn wh_1_c16_assigning_leaves_to_budget_at_the_net_deposit() {
		let w = World::new();
		assert_eq!(w.to_budget(NOVEMBER), 0);
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert_eq!(w.to_budget(NOVEMBER), 400_000);
		let want = [-50_000, -20_000, -30_600, -40_000, -10_000, -15_000];
		for (name, available) in ENVELOPES.iter().zip(want) {
			assert_eq!(w.available(NOVEMBER, name), available, "{name}");
		}

		let before = w.data();
		let offer = w.offer(&pay).unwrap();
		assert_eq!(w.data(), before, "TB-12.5: the read writes nothing");
		assert_eq!(amounts(&offer), named(&C16));
		assert_eq!(offer.total, 165_600);
		assert_eq!(offer.envelopes, 6);
		assert_eq!(offer.to_budget_after, 234_400);
		assert_eq!(offer.month, NOVEMBER);
		assert!(!offer.requires_confirm);
		assert!(offer.rows.iter().all(|r| !r.hidden && r.short_by == 0));

		let undo_before = w.undo_title();
		w.assign(&pay).unwrap();
		assert_eq!(w.undo_title(), Some("Assign Withholding"));
		let deposit = w.data().transactions[&veritas_domain::TransactionId::new("pay")]
			.amount
			.minor();
		assert_eq!(deposit, 234_400);
		assert_eq!(
			w.to_budget(NOVEMBER),
			deposit,
			"the cash the paycheck added"
		);
		for name in ENVELOPES {
			assert_eq!(w.available(NOVEMBER, name), 0, "{name}");
		}
		let note = w.note("2026-11").unwrap();
		assert_eq!(note.lines().count(), 6);
		assert!(
			note.lines()
				.next()
				.unwrap()
				.starts_with("- Reassigned 500.00 from To Budget \u{2192} Federal on ")
		);

		w.core.undo().unwrap();
		assert_eq!(w.undo_title(), undo_before, "one undo step");
		assert_eq!(budgeted_cells(&w.data()), budgeted_cells(&before));
		assert_eq!(
			w.note("2026-11"),
			None,
			"the month's note comes back exactly"
		);
		assert_eq!(w.to_budget(NOVEMBER), 400_000);
	}

	#[test]
	fn wh_2_withholding_that_varies_adds_to_what_was_budgeted() {
		let w = World::new();
		w.plain("last", "2026-11-03", 70_000, &w.salary);
		w.budget(DECEMBER, "Federal", 50_000);
		w.budget(DECEMBER, "State", 20_000);
		assert_eq!(w.to_budget(DECEMBER), 0);
		let children = [
			("Federal", 62_000),
			("State", 24_800),
			("FICA", 30_600),
			("Retirement", 40_000),
			("HSA", 10_000),
			("Health", 15_000),
		];
		let pay = w.paycheck("pay", "2026-12-05", 400_000, &children);
		assert_eq!(w.to_budget(DECEMBER), 400_000);
		assert_eq!(w.available(DECEMBER, "Federal"), -12_000);
		assert_eq!(w.available(DECEMBER, "State"), -4_800);

		let offer = w.offer(&pay).unwrap();
		assert_eq!(offer.month, DECEMBER);
		assert_eq!(
			amounts(&offer),
			named(&[
				("Federal", 12_000),
				("State", 4_800),
				("FICA", 30_600),
				("Retirement", 40_000),
				("HSA", 10_000),
				("Health", 15_000),
			])
		);
		assert_eq!(offer.total, 112_400);

		w.assign(&pay).unwrap();
		assert_eq!(w.budgeted(DECEMBER, "Federal"), 62_000);
		assert_eq!(w.budgeted(DECEMBER, "State"), 24_800);
		assert_eq!(w.to_budget(DECEMBER), 287_600);
		assert_eq!(70_000 + 217_600, 287_600, "carried plus the deposit");
	}

	#[test]
	fn wh_3_an_envelope_already_covered_is_not_listed() {
		let w = World::new();
		w.plain("last", "2026-10-20", 15_000, &w.salary);
		w.budget(NOVEMBER, "Health", 15_000);
		assert_eq!(w.to_budget(NOVEMBER), 0);
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert_eq!(w.available(NOVEMBER, "Health"), 0);
		assert_eq!(w.to_budget(NOVEMBER), 400_000);

		let offer = w.offer(&pay).unwrap();
		assert_eq!(offer.envelopes, 5);
		assert_eq!(offer.total, 150_600);
		assert!(offer.rows.iter().all(|row| row.name != "Health"));
		w.assign(&pay).unwrap();
		assert_eq!(w.to_budget(NOVEMBER), 249_400);
		assert_eq!(234_400 + 15_000, 249_400);
	}

	#[test]
	fn wh_4_declining_writes_nothing_and_next_month_carries_the_overspending() {
		let w = World::new();
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		let before = w.data();
		assert!(w.offer(&pay).is_some());
		assert_eq!(
			w.data(),
			before,
			"Not now is the read alone: nothing written"
		);
		w.budget(NOVEMBER, "Other", 400_000);
		assert_eq!(w.to_budget(NOVEMBER), 0);
		assert_eq!(
			w.to_budget(DECEMBER),
			-165_600,
			"Overbudgeted $1,656.00 next month"
		);
		assert_eq!(400_000 - 234_400, 165_600);

		let accepted = World::new();
		let pay = accepted.paycheck("pay", "2026-11-10", 400_000, &C16);
		accepted.assign(&pay).unwrap();
		accepted.budget(NOVEMBER, "Other", 234_400);
		assert_eq!(accepted.to_budget(NOVEMBER), 0);
		assert_eq!(accepted.to_budget(DECEMBER), 0);
	}

	#[test]
	fn wh_5_the_cap_stops_at_what_to_budget_has() {
		let w = World::new();
		w.budget(NOVEMBER, "Other", 300_000);
		assert_eq!(w.to_budget(NOVEMBER), -300_000);
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert_eq!(w.to_budget(NOVEMBER), 100_000);

		let offer = w.offer(&pay).unwrap();
		assert_eq!(offer.total, 100_000);
		assert_eq!(offer.envelopes, 3);
		assert_eq!(offer.to_budget_after, 0);
		let rows: Vec<_> = offer
			.rows
			.iter()
			.map(|r| (r.name.as_str(), r.amount, r.short_by))
			.collect();
		assert_eq!(
			rows,
			[
				("Federal", 50_000, 0),
				("State", 20_000, 0),
				("FICA", 30_000, 600),
				("Retirement", 0, 40_000),
				("HSA", 0, 10_000),
				("Health", 0, 15_000),
			]
		);
		assert_eq!(
			offer.rows.iter().map(|r| r.short_by).sum::<i64>(),
			165_600 - 100_000
		);

		w.assign(&pay).unwrap();
		assert_eq!(w.to_budget(NOVEMBER), 0);
		assert_eq!(w.available(NOVEMBER, "FICA"), -600);
		assert_eq!(w.available(NOVEMBER, "Retirement"), -40_000);
		assert_eq!(w.available(NOVEMBER, "HSA"), -10_000);
		assert_eq!(w.available(NOVEMBER, "Health"), -15_000);
	}

	#[test]
	fn wh_6_overspending_from_before_the_paycheck_is_left_alone() {
		let w = World::new();
		w.plain("gas", "2026-11-02", -8_000, &w.envelope("Federal"));
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert_eq!(w.available(NOVEMBER, "Federal"), -58_000);
		let before = w.to_budget(NOVEMBER);

		let offer = w.offer(&pay).unwrap();
		let federal = &offer.rows[0];
		assert_eq!((federal.name.as_str(), federal.amount), ("Federal", 50_000));
		assert_eq!(federal.short_by, 0);
		assert_eq!(offer.to_budget_after, before - 165_600);

		w.assign(&pay).unwrap();
		assert_eq!(w.available(NOVEMBER, "Federal"), -8_000);
	}

	#[test]
	fn wh_6b_an_edit_is_left_to_assign_to_underfunded() {
		let w = World::new();
		w.plain("gas", "2026-11-02", -8_000, &w.envelope("Federal"));
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		w.assign(&pay).unwrap();
		let edited: Vec<_> = C16
			.iter()
			.map(|&(name, amount)| (name, if name == "Federal" { 50_100 } else { amount }))
			.collect();
		let line = |category: String, amount: i64, id: Option<String>| SplitLineDraft {
			id,
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category),
			notes: None,
		};
		let data = w.data();
		let mut ids: BTreeMap<String, String> = BTreeMap::new();
		for child in data.transactions.values() {
			if matches!(&child.split, veritas_domain::SplitRole::Child { parent } if parent.as_str() == "pay")
			{
				ids.insert(
					child.category.clone().unwrap().to_string(),
					child.id.to_string(),
				);
			}
		}
		let mut splits = vec![line(w.salary.clone(), 400_000, ids.get(&w.salary).cloned())];
		for (name, amount) in &edited {
			let category = w.envelope(name);
			let id = ids.get(&category).cloned();
			splits.push(line(category, -amount, id));
		}
		w.core
			.perform(Command::EditTransaction {
				transaction_id: "pay".to_owned(),
				transaction: TransactionDraft {
					id: None,
					account_id: w.account.clone(),
					date: "2026-11-10".to_owned(),
					amount: 234_300,
					payee_id: None,
					payee_name: Some("Employer".to_owned()),
					category_id: None,
					notes: None,
					cleared: false,
					splits,
				},
			})
			.unwrap();
		assert_eq!(w.available(NOVEMBER, "Federal"), -8_100);
		w.core
			.perform(Command::AssignToUnderfunded { month: NOVEMBER })
			.unwrap();
		assert_eq!(
			w.available(NOVEMBER, "Federal"),
			0,
			"TB-3.2 covers all 8100"
		);
	}

	#[test]
	fn wh_7_a_hidden_envelope_is_planned_labelled_and_stays_hidden() {
		let w = World::new();
		w.core
			.perform(Command::SetCategoryHidden {
				category_id: w.envelope("Health"),
				hidden: true,
			})
			.unwrap();
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		let offer = w.offer(&pay).unwrap();
		let health = offer.rows.last().unwrap();
		assert_eq!(
			(health.name.as_str(), health.amount, health.hidden),
			("Health", 15_000, true)
		);
		assert_eq!(offer.total, 165_600);
		w.assign(&pay).unwrap();
		assert_eq!(w.available(NOVEMBER, "Health"), 0);
		let data = w.data();
		assert!(data.categories[&CategoryId::new(w.envelope("Health"))].hidden);
	}

	#[test]
	fn wh_8_the_read_says_nothing_when_there_is_nothing_to_offer() {
		// A deposit with no negative child.
		let w = World::new();
		let line = |category: &str, amount: i64| SplitLineDraft {
			id: None,
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.to_owned()),
			notes: None,
		};
		let split = |id: &str, amount: i64, splits: Vec<SplitLineDraft>| {
			w.core
				.perform(Command::AddTransaction {
					transaction: TransactionDraft {
						id: Some(id.to_owned()),
						account_id: w.account.clone(),
						date: "2026-11-10".to_owned(),
						amount,
						payee_id: None,
						payee_name: None,
						category_id: None,
						notes: None,
						cleared: false,
						splits,
					},
				})
				.unwrap();
		};
		split(
			"bonus",
			400_000,
			vec![
				line(&w.salary, 300_000),
				line(&w.envelope("Federal"), 100_000),
			],
		);
		assert_eq!(w.offer("bonus"), None, "no negative child");
		// A gross wage with no income-kind child.
		split(
			"refunds",
			234_400,
			vec![
				line(&w.envelope("Other"), 400_000),
				line(&w.envelope("Federal"), -165_600),
			],
		);
		assert_eq!(w.offer("refunds"), None, "no income-kind child");
		assert_eq!(w.offer("missing"), None);
		w.plain("plain", "2026-11-11", 5_000, &w.salary);
		assert_eq!(w.offer("plain"), None, "not a split");

		// A tracking budget.
		let pay = w.paycheck("pay", "2026-11-12", 400_000, &C16);
		assert!(w.offer(&pay).is_some());
		let tracking = w.read(|data, sheet| {
			let mut data = data.clone();
			data.budget_type = veritas_domain::BudgetType::Tracking;
			offer(&data, sheet, &pay).unwrap()
		});
		assert_eq!(tracking, None);

		// A month the budget has not created, and the command refuses it too.
		let far = w.paycheck("far", "2031-01-10", 400_000, &C16);
		assert_eq!(w.offer(&far), None);
		let undo = w.undo_title();
		let refused = w.assign(&far).unwrap_err();
		assert!(
			matches!(&refused, crate::FfiError::Invalid { message } if message == "There's nothing to assign right now.")
		);
		assert_eq!(w.undo_title(), undo, "no undo step");
	}

	#[test]
	fn wh_8_every_envelope_already_covered_and_no_money_to_assign() {
		let w = World::new();
		w.plain("last", "2026-10-20", 165_600, &w.salary);
		for (name, amount) in C16 {
			w.budget(NOVEMBER, name, amount);
		}
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert!(
			ENVELOPES
				.iter()
				.all(|name| w.available(NOVEMBER, name) == 0)
		);
		assert_eq!(w.offer(&pay), None, "available >= 0 everywhere");

		let w = World::new();
		w.budget(NOVEMBER, "Other", 400_000);
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		assert_eq!(w.to_budget(NOVEMBER), 0);
		assert_eq!(w.offer(&pay), None, "To Budget is 0 after the save");
		let (data, undo) = (w.data(), w.undo_title());
		let refused = w.assign(&pay).unwrap_err();
		assert!(
			matches!(&refused, crate::FfiError::Invalid { message } if message == "There's nothing to assign right now.")
		);
		assert_eq!(w.data(), data, "nothing written");
		assert_eq!(w.undo_title(), undo, "no undo step");
	}

	#[test]
	fn the_command_refuses_a_missing_transaction_and_a_plain_one() {
		let w = World::new();
		w.plain("plain", "2026-11-11", 5_000, &w.salary);
		let (data, undo) = (w.data(), w.undo_title());
		assert!(matches!(
			w.assign("gone"),
			Err(crate::FfiError::NotFound { .. })
		));
		assert!(matches!(
			w.assign("plain"),
			Err(crate::FfiError::Invalid { message }) if message == "not a gross-split paycheck"
		));
		assert_eq!(w.data(), data);
		assert_eq!(w.undo_title(), undo);
	}

	#[test]
	fn wh_9_a_debt_principal_child_is_a_withholding_envelope() {
		let w = World::new();
		let data = w.data();
		let loan = data
			.categories
			.values()
			.find(|c| {
				!c.tombstone
					&& data.category_kind(&c.id) == veritas_domain::CategoryKind::DebtPrincipal
			})
			.unwrap();
		let (loan, loan_name) = (loan.id.to_string(), loan.name.clone());
		let line = |category: &str, amount: i64| SplitLineDraft {
			id: None,
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.to_owned()),
			notes: None,
		};
		let mut splits = vec![line(&w.salary, 400_000)];
		splits.extend(
			C16.iter()
				.map(|(name, amount)| line(&w.envelope(name), -amount)),
		);
		splits.push(line(&loan, -5_000));
		w.core
			.perform(Command::AddTransaction {
				transaction: TransactionDraft {
					id: Some("pay".to_owned()),
					account_id: w.account.clone(),
					date: "2026-11-10".to_owned(),
					amount: 229_400,
					payee_id: None,
					payee_name: None,
					category_id: None,
					notes: None,
					cleared: false,
					splits,
				},
			})
			.unwrap();
		let offer = w.offer("pay").unwrap();
		assert_eq!(offer.total, 170_600);
		assert!(
			offer
				.rows
				.iter()
				.any(|r| r.name == loan_name && r.amount == 5_000)
		);
		w.assign("pay").unwrap();
		assert_eq!(w.to_budget(NOVEMBER), 229_400);
	}

	#[test]
	fn wh_10_a_yen_budget_without_the_marker_carries_the_notice() {
		let w = World::new();
		w.budget(NOVEMBER, "Other", 1_000);
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &C16);
		let confirm = |stamped: bool| {
			w.read(|data, _| {
				let mut data = data.clone();
				data.format.currency_code = Some("JPY".to_owned());
				data.settings.remove(&SettingKey::AmountScale);
				if stamped {
					data.settings
						.insert(SettingKey::AmountScale, SettingKey::ONE_SCALE.to_owned());
				}
				let sheet =
					EnvelopeSheet::compute(&data, crate::budget::civil_date(TODAY).unwrap())
						.unwrap();
				offer(&data, &sheet, &pay).unwrap().unwrap()
			})
		};
		let unstamped = confirm(false);
		assert!(unstamped.requires_confirm);
		assert_eq!(unstamped.total, 165_600, "the same plan, with the notice");
		assert!(!confirm(true).requires_confirm);
		assert_eq!(
			w.budgeted(NOVEMBER, "Federal"),
			0,
			"nothing is written until Assign"
		);
		assert!(!w.offer(&pay).unwrap().requires_confirm, "USD");
	}

	#[test]
	fn the_plan_follows_the_budget_screens_order_not_the_paychecks() {
		let w = World::new();
		let reversed: Vec<_> = C16.iter().rev().copied().collect();
		let pay = w.paycheck("pay", "2026-11-10", 400_000, &reversed);
		assert_eq!(amounts(&w.offer(&pay).unwrap()), named(&C16));
	}

	#[test]
	fn a_month_is_the_transactions_not_todays() {
		let w = World::new();
		let pay = w.paycheck("pay", "2026-12-05", 400_000, &C16);
		assert_eq!(w.offer(&pay).unwrap().month, DECEMBER);
	}
}
