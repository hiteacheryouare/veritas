use std::collections::BTreeSet;

use veritas_domain::{
	BudgetData, Change, CivilDate, CoreError, EntityRef, Row, TransactionId, YearMonth,
};
use veritas_engine::{BudgetRange, EnvelopeSheet, SheetChange};

use crate::bus::ChangeSet;

/// Actual's envelope sheet for the loaded budget, kept between calls so the
/// Budget screen and budget commands don't recompute it (R-PERF-2). Each
/// commit tells it what changed, and it recomputes only from there.
#[derive(Clone, Default)]
pub(crate) struct SheetCache {
	sheet: Option<EnvelopeSheet>,
	/// Every month the session has created, and the latest date it saw. A
	/// rebuilt sheet keeps them, and only reopening the budget lets the range
	/// shrink (PAR-1 rule 2).
	created: Option<(BudgetRange, CivilDate)>,
}

/// A copy of the budget and its sheet to try changes on, one after another.
/// The sheet follows each as it follows a commit.
pub struct Trial {
	data: BudgetData,
	sheet: SheetCache,
}

impl Trial {
	pub fn new(data: &BudgetData, sheet: &EnvelopeSheet) -> Trial {
		Trial {
			data: data.clone(),
			sheet: SheetCache {
				sheet: Some(sheet.clone()),
				created: Some((sheet.range(), sheet.today())),
			},
		}
	}

	/// Applies `rows` and returns what they touched.
	pub fn apply(&mut self, rows: &[Row]) -> BTreeSet<EntityRef> {
		let mut entities = BTreeSet::new();
		for row in rows {
			let change = Change::put(&self.data, row.clone());
			entities.insert(change.entity());
			change.apply(&mut self.data);
		}
		let changed = ChangeSet {
			entities,
			everything: false,
		};
		self.sheet.refresh(&self.data, &changed);
		changed.entities
	}

	pub fn read(&mut self, today: CivilDate) -> Result<(&BudgetData, &EnvelopeSheet), CoreError> {
		Ok((&self.data, self.sheet.get(&self.data, today)?))
	}
}

impl SheetCache {
	/// The sheet as of `today`, whose month decides the months Actual creates.
	pub(crate) fn get(
		&mut self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<&EnvelopeSheet, CoreError> {
		let stale = self
			.sheet
			.as_ref()
			.is_none_or(|sheet| sheet.today() != today);
		if stale {
			// Actual's months only grow while its clock moves on. A date
			// earlier than the session's is another day's view of the file,
			// which Actual would open afresh, so it starts from its range.
			let kept = self
				.created
				.filter(|(_, seen)| today >= *seen)
				.map(|(range, _)| range);
			let fresh = BudgetRange::of(data, today)?;
			let range = kept.map_or(fresh, |kept| kept.union(fresh));
			self.created = Some((range, today));
			self.sheet = Some(EnvelopeSheet::compute_over(data, today, range)?);
		}
		self.sheet
			.as_ref()
			.ok_or_else(|| CoreError::Internal("the envelope sheet went missing".to_owned()))
	}

	/// Actual's `get-budget-bounds`, asked each time the Budget screen opens:
	/// months up to three past the latest allocation are created now.
	pub(crate) fn refresh_range(
		&mut self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<(), CoreError> {
		self.get(data, today)?;
		if let Some(sheet) = self.sheet.as_mut() {
			sheet.extend_range(data)?;
			self.created = Some((sheet.range(), sheet.today()));
		}
		Ok(())
	}

	/// Drops the sheet, keeping the months it had, for a rebuild on the next read.
	pub(crate) fn clear(&mut self) {
		self.sheet = None;
	}

	/// A budget opened again starts from Actual's range for it.
	pub(crate) fn reset(&mut self) {
		self.sheet = None;
		self.created = None;
	}

	/// Brings the sheet up to date with a commit, undo or redo. If that fails,
	/// the sheet is dropped and rebuilt on the next read.
	pub(crate) fn refresh(&mut self, data: &BudgetData, changed: &ChangeSet) {
		let Some(sheet) = self.sheet.as_mut() else {
			return;
		};
		if changed.everything {
			self.sheet = None;
			return;
		}
		let mut structure = false;
		let mut first_month: Option<YearMonth> = None;
		let mut transactions: BTreeSet<TransactionId> = BTreeSet::new();
		for entity in &changed.entities {
			match entity {
				EntityRef::Account(_)
				| EntityRef::Category(_)
				| EntityRef::CategoryGroup(_)
				| EntityRef::CategoryMapping(_) => structure = true,
				EntityRef::BudgetCell(month, _) | EntityRef::Hold(month) => {
					first_month = Some(first_month.map_or(*month, |m| m.min(*month)));
				}
				EntityRef::Transaction(id) => {
					transactions.insert(id.clone());
				}
				_ => {}
			}
		}
		let updated = if structure {
			sheet.apply(data, SheetChange::Structure)
		} else {
			let ids: Vec<TransactionId> = transactions.into_iter().collect();
			let by_transactions = if ids.is_empty() {
				Ok(())
			} else {
				sheet.apply(data, SheetChange::Transactions(&ids))
			};
			by_transactions.and_then(|()| match first_month {
				Some(month) => sheet.apply(data, SheetChange::Month(month)),
				None => Ok(()),
			})
		};
		match updated {
			Ok(()) => self.created = Some((sheet.range(), sheet.today())),
			Err(_) => self.sheet = None,
		}
	}
}
