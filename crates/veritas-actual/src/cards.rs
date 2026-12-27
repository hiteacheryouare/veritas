use veritas_domain::{BudgetData, CardMove, Money, SplitRole, TransactionId};

/// EXP-6.4: takes out the set-aside records of card rows that were deleted,
/// split or moved off their card in Actual, and returns the ones that moved
/// budget for the import summary. That budget stays where Actual shows it.
pub fn drop_orphaned_set_asides(data: &mut BudgetData) -> Vec<CardMove> {
	let orphans: Vec<TransactionId> = data
		.card_moves
		.values()
		.filter(|row| !still_on_its_card(data, row))
		.map(|row| row.transaction.clone())
		.collect();
	orphans
		.iter()
		.filter_map(|id| data.card_moves.remove(id))
		.filter(|record| record.amount != Money::ZERO)
		.collect()
}

/// WAL-5.1: a card reopened in Actual isn't put away, so the date it was goes.
pub fn clear_put_away_on_open(data: &mut BudgetData) {
	let accounts = &data.accounts;
	for card in data.cards.values_mut() {
		let is_open = card
			.account
			.as_ref()
			.and_then(|account| accounts.get(account))
			.is_some_and(|account| !account.closed);
		if is_open {
			card.put_away_on = None;
		}
	}
}

fn still_on_its_card(data: &BudgetData, record: &CardMove) -> bool {
	let Some(row) = data.transactions.get(&record.transaction) else {
		return false;
	};
	let parent_is_live = match &row.split {
		SplitRole::Child { parent } => data
			.transactions
			.get(parent)
			.is_some_and(|parent| !parent.tombstone),
		_ => true,
	};
	!row.tombstone
		&& row.split != SplitRole::Parent
		&& parent_is_live
		&& row.account == record.account
}
