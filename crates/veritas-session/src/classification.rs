use std::borrow::Cow;
use std::collections::BTreeSet;
use std::sync::{Mutex, OnceLock, PoisonError};

use veritas_domain::{BudgetData, EntityRef, TransactionId};
use veritas_reports::{Classification, classify};

use crate::bus::ChangeSet;

/// Every row's kind for the loaded budget, kept between report calls so a
/// report reads it instead of classifying the whole history again (R-PERF-4).
/// A commit that writes only transactions leaves it in place, and the next
/// report updates just the rows those writes reach. A commit that touches
/// anything else classification reads drops it, and the next report
/// rebuilds it.
#[derive(Default)]
pub(crate) struct ClassificationCache {
	classification: Option<Classification>,
	/// Transactions written since `classification` was last brought up to date.
	written: BTreeSet<TransactionId>,
}

impl ClassificationCache {
	pub(crate) fn get(&mut self, data: &BudgetData) -> &Classification {
		let written = std::mem::take(&mut self.written);
		if let Some(classification) = &mut self.classification
			&& !written.is_empty()
		{
			classification.reclassify(data, &written);
		}
		self.classification.get_or_insert_with(|| classify(data))
	}

	/// Runs `read` with a classification that is only worked out when `read`
	/// asks for it, and keeps it afterwards.
	pub(crate) fn lend<T>(
		&mut self,
		data: &BudgetData,
		read: impl FnOnce(&ClassificationWhenAsked) -> T,
	) -> T {
		let lent = ClassificationWhenAsked {
			data,
			written: std::mem::take(&mut self.written),
			stale: Mutex::new(self.classification.take()),
			ready: OnceLock::new(),
		};
		let answer = read(&lent);
		if let Some(classification) = lent.ready.into_inner() {
			self.classification = Some(classification);
		} else {
			self.classification = lent
				.stale
				.into_inner()
				.unwrap_or_else(PoisonError::into_inner);
			self.written = lent.written;
		}
		answer
	}

	pub(crate) fn clear(&mut self) {
		self.classification = None;
		self.written.clear();
	}

	pub(crate) fn refresh(&mut self, changed: &ChangeSet) {
		let rebuild = changed.everything
			|| changed.entities.iter().any(|entity| {
				affects_classification(entity) && !matches!(entity, EntityRef::Transaction(_))
			});
		if rebuild {
			self.clear();
			return;
		}
		if self.classification.is_some() {
			for entity in &changed.entities {
				if let EntityRef::Transaction(id) = entity {
					self.written.insert(id.clone());
				}
			}
		}
	}
}

/// The classification, worked out by the first thread that asks for it. Work
/// that doesn't need it can go on meanwhile, and any other thread that asks
/// waits for the same one.
pub struct ClassificationWhenAsked<'a> {
	data: &'a BudgetData,
	written: BTreeSet<TransactionId>,
	stale: Mutex<Option<Classification>>,
	ready: OnceLock<Classification>,
}

impl ClassificationWhenAsked<'_> {
	pub fn get(&self) -> &Classification {
		self.ready.get_or_init(|| {
			let stale = self
				.stale
				.lock()
				.unwrap_or_else(PoisonError::into_inner)
				.take();
			match stale {
				Some(mut classification) => {
					if !self.written.is_empty() {
						classification.reclassify(self.data, &self.written);
					}
					classification
				}
				None => classify(self.data),
			}
		})
	}
}

/// `before` brought up to date with `entities`, which `data` already has.
pub(crate) fn followed<'a>(
	before: &'a Classification,
	data: &BudgetData,
	entities: &BTreeSet<EntityRef>,
) -> Cow<'a, Classification> {
	let mut written = BTreeSet::new();
	for entity in entities.iter().filter(|one| affects_classification(one)) {
		let EntityRef::Transaction(id) = entity else {
			return Cow::Owned(classify(data));
		};
		written.insert(id.clone());
	}
	if written.is_empty() {
		return Cow::Borrowed(before);
	}
	let mut kept = before.clone();
	kept.reclassify(data, &written);
	Cow::Owned(kept)
}

/// Rows a classification never reads. Anything else, including entities
/// added later, drops the cache.
fn affects_classification(entity: &EntityRef) -> bool {
	!matches!(
		entity,
		EntityRef::BudgetCell(..)
			| EntityRef::Hold(_)
			| EntityRef::Note(_)
			| EntityRef::Rule(_)
			| EntityRef::Schedule(_)
			| EntityRef::Tag(_)
			| EntityRef::TaxTag(_)
			| EntityRef::Setting(_)
			| EntityRef::Format
			| EntityRef::Goal(_)
			| EntityRef::CustomReport(_)
			| EntityRef::DashboardPage(_)
			| EntityRef::Widget(_)
			| EntityRef::WidgetOverride(_)
			| EntityRef::ReportCard(_)
			| EntityRef::StatementPacket(_)
			| EntityRef::Pin(_)
			| EntityRef::MigrationApplied(_)
			| EntityRef::AccountIdentity(_)
			| EntityRef::CategoryEmoji(_)
			| EntityRef::ImportSource(_)
			| EntityRef::Card(_)
			| EntityRef::CardMove(_)
			| EntityRef::AiProposal(_)
			| EntityRef::AiDecision(_)
	)
}

#[cfg(test)]
mod tests {
	use veritas_domain::{BudgetType, CategoryId, TransactionId, YearMonth};

	use super::*;

	fn changed(entities: Vec<EntityRef>) -> ChangeSet {
		ChangeSet {
			entities: entities.into_iter().collect(),
			..ChangeSet::default()
		}
	}

	#[test]
	fn budget_and_transaction_edits_keep_the_classification_and_others_drop_it() {
		let data = BudgetData::empty(BudgetType::Envelope);
		let mut cache = ClassificationCache::default();
		cache.get(&data);
		let month = YearMonth::new(2026, 11).unwrap();
		cache.refresh(&changed(vec![
			EntityRef::BudgetCell(month, CategoryId::new("food")),
			EntityRef::Hold(month),
		]));
		assert!(cache.classification.is_some());
		assert!(cache.written.is_empty());

		cache.refresh(&changed(vec![EntityRef::Transaction(TransactionId::new(
			"t",
		))]));
		assert!(cache.classification.is_some());
		assert_eq!(cache.written.len(), 1);
		cache.get(&data);
		assert!(cache.written.is_empty());

		cache.refresh(&changed(vec![
			EntityRef::Transaction(TransactionId::new("t")),
			EntityRef::Category(CategoryId::new("food")),
		]));
		assert!(cache.classification.is_none());
		assert!(cache.written.is_empty());

		// A reconciliation flag lives in transaction metadata, which
		// `reclassify` doesn't follow, so it classifies afresh.
		cache.get(&data);
		cache.refresh(&changed(vec![EntityRef::Transaction(TransactionId::new(
			"t",
		))]));
		cache.refresh(&changed(vec![EntityRef::TransactionMeta(
			TransactionId::new("t"),
		)]));
		assert!(cache.classification.is_none());
		assert!(cache.written.is_empty());

		cache.get(&data);
		cache.refresh(&ChangeSet {
			everything: true,
			..ChangeSet::default()
		});
		assert!(cache.classification.is_none());
	}

	#[test]
	fn a_lent_classification_is_kept_whether_or_not_it_was_asked_for() {
		let data = BudgetData::empty(BudgetType::Envelope);
		let written = changed(vec![EntityRef::Transaction(TransactionId::new("t"))]);
		let mut cache = ClassificationCache::default();
		cache.lend(&data, |_| ());
		assert!(cache.classification.is_none());

		cache.lend(&data, |lent| {
			std::thread::scope(|scope| {
				let asked: Vec<_> = (0..4)
					.map(|_| scope.spawn(|| std::ptr::from_ref(lent.get()).addr()))
					.collect();
				let first = std::ptr::from_ref(lent.get()).addr();
				for thread in asked {
					assert_eq!(thread.join().unwrap(), first, "one classification for all");
				}
			});
		});
		assert!(cache.classification.is_some());

		cache.refresh(&written);
		cache.lend(&data, |_| ());
		assert!(cache.classification.is_some());
		assert_eq!(cache.written.len(), 1, "still to bring up to date");
		cache.lend(&data, |lent| {
			lent.get();
		});
		assert!(cache.classification.is_some());
		assert!(cache.written.is_empty());
	}
}
