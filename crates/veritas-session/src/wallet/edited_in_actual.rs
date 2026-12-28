//! EXP-6.4: a card row deleted, split or moved in Actual took its budget
//! nowhere, so the import summary says what to move. That is what the same
//! edit made here would have moved, so the rule itself works it out: each row
//! is put back as it was, and the file's rows are the command.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, BudgetType, CardMove, CategoryId, CivilDate, CoreError, Money, Row,
	SplitRole, Transaction, TransactionId, YearMonth,
};
use veritas_engine::{Envelope, EnvelopeSheet};

use super::page::BudgetMoved;
use super::set_asides::{Origin, SetAside, card_effects, is_usable, live, place};
use crate::transactions::alive;

/// One budget move that puts right what an edit in Actual left behind.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardRowEdit {
	/// The card the row was on.
	pub account: AccountId,
	pub change: CardRowChange,
	pub to_move: BudgetMoved,
	/// It moves on what earlier steps for the same row bring into its envelope.
	pub follows_another: bool,
	/// Which of its envelopes Move budget lists only with hidden ones shown.
	pub hidden: Vec<CategoryId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CardRowChange {
	/// Deleted, or on an account that isn't a gift or tracked transit card.
	/// The whole set-aside is to go back.
	Gone,
	/// Split, or written again another way.
	Changed,
	MovedTo(AccountId),
}

/// `dropped` are the records already taken out of `data`.
pub(crate) fn card_row_edits(
	data: &BudgetData,
	dropped: &[CardMove],
	today: CivilDate,
) -> Result<Vec<CardRowEdit>, CoreError> {
	if dropped.is_empty() || data.budget_type != BudgetType::Envelope {
		return Ok(Vec::new());
	}
	let file = File::new(data);
	let mut before = data.clone();
	let entries: Vec<Entry> = entries(&file, dropped)
		.into_iter()
		.filter_map(|entry| entry.put_back(&file, &mut before))
		.collect();
	let rows: Vec<Row> = entries
		.iter()
		.flat_map(|entry| &entry.rows)
		.filter_map(|id| data.transactions.get(id))
		.map(|row| Row::Transaction(row.clone()))
		.collect();
	let sheet = EnvelopeSheet::compute(&before, today)?;
	let (_, effects, _) = card_effects(&before, &sheet, &rows, Origin::Schedule, today)?;

	let is_known = |step: &SetAside| {
		entries
			.iter()
			.any(|entry| entry.rows.contains(&step.transaction))
	};
	if !effects.set_asides.iter().all(is_known) {
		return Ok(Vec::new());
	}
	let mut edits = Vec::new();
	for entry in &entries {
		let steps: Vec<&SetAside> = effects
			.set_asides
			.iter()
			.filter(|step| entry.rows.contains(&step.transaction))
			.collect();
		let change = change(data, &before, entry);
		let moves = net(&steps)?;
		edits.extend(moves.iter().enumerate().map(|(index, to_move)| {
			CardRowEdit {
				account: entry.account.clone(),
				change: change.clone(),
				follows_another: moves[..index]
					.iter()
					.any(|earlier| earlier.month != to_move.month && earlier.to == to_move.from),
				hidden: hidden(data, to_move),
				to_move: to_move.clone(),
			}
		}));
	}
	Ok(edits)
}

/// The rows as Actual left them.
struct File<'a> {
	data: &'a BudgetData,
	/// The lines of each split, deleted ones too.
	lines: BTreeMap<&'a TransactionId, Vec<&'a Transaction>>,
	/// Deleted rows by the row they were the other side of. Splitting one side
	/// of a transfer deletes the other and clears only the split one's link
	/// (`loot-core/src/server/transactions/transfer.ts`, `removeTransfer`).
	deleted_sides: BTreeMap<&'a TransactionId, &'a Transaction>,
}

impl<'a> File<'a> {
	fn new(data: &'a BudgetData) -> Self {
		let mut lines: BTreeMap<_, Vec<_>> = BTreeMap::new();
		let mut deleted_sides = BTreeMap::new();
		for row in data.transactions.values() {
			if let SplitRole::Child { parent } = &row.split {
				lines.entry(parent).or_default().push(row);
			}
			if row.tombstone
				&& let Some(leg) = &row.transfer
			{
				deleted_sides.insert(leg, row);
			}
		}
		File {
			data,
			lines,
			deleted_sides,
		}
	}

	fn row(&self, id: &TransactionId) -> Option<&'a Transaction> {
		self.data.transactions.get(id)
	}

	fn leg(&self, row: &Transaction) -> Option<&'a Transaction> {
		self.row(row.transfer.as_ref()?)
	}

	fn is_on_card(&self, row: &Transaction) -> bool {
		alive(self.data, row) && self.data.stored_value_card(&row.account).is_some()
	}

	/// What `row` was when it got `record`, or `None` when the file fits more
	/// than one answer.
	fn was(&self, record: &'a CardMove, row: &'a Transaction) -> Option<Line<'a>> {
		let line = |leg| Some(Line { record, row, leg });
		let between_cards = record.other_account.is_some();
		let filed = record.other.is_some() && !between_cards;
		let spent = record.amount < Money::ZERO
			|| (record.amount == Money::ZERO && row.amount < Money::ZERO);
		if filed && spent {
			return line(None);
		}
		if between_cards && self.shared_until_a_card_changed(record) {
			return None;
		}
		let leg = self
			.leg(row)
			.or_else(|| self.deleted_sides.get(&row.id).copied());
		match leg {
			None if between_cards || self.may_be_linked_again(record, row) => None,
			None => line(None),
			// The transfer could be Actual's doing, and the record a refund's
			// or a gift's.
			Some(leg) if !between_cards && !row.tombstone && (filed || self.is_on_card(leg)) => {
				None
			}
			leg => line(leg),
		}
	}

	/// The record of a transfer within one envelope is 0, and the share that
	/// follows a card to another envelope is the row's amount, which Actual may
	/// have changed.
	fn shared_until_a_card_changed(&self, record: &CardMove) -> bool {
		let envelope = live(self.data, &record.envelope);
		let other = record.other.as_ref().and_then(|id| live(self.data, id));
		let has_changed = |account: &AccountId| {
			self.data.stored_value_card(account).is_some_and(|card| {
				card.envelope.as_ref().and_then(|id| live(self.data, id)) != envelope
			})
		};
		envelope == other
			&& [Some(&record.account), record.other_account.as_ref()]
				.into_iter()
				.flatten()
				.any(has_changed)
	}

	/// Deleting a load on its card keeps the split line that paid for it and
	/// clears both links, and that line may have been made a load again.
	fn may_be_linked_again(&self, record: &CardMove, row: &Transaction) -> bool {
		let loaded = record.amount.checked_add(record.owed).ok();
		self.data.transactions.values().any(|new| {
			(new.amount == row.amount || Some(new.amount) == loaded)
				&& self.is_on_card(new)
				&& !self.data.card_moves.contains_key(&new.id)
				&& self
					.leg(new)
					.is_some_and(|leg| matches!(leg.split, SplitRole::Child { .. }))
		})
	}
}

/// A row on a card as its record has it.
struct Line<'a> {
	record: &'a CardMove,
	row: &'a Transaction,
	/// The other side, when it was a transfer.
	leg: Option<&'a Transaction>,
}

impl<'a> Line<'a> {
	fn sides(&self) -> impl Iterator<Item = &'a Transaction> {
		[Some(self.row), self.leg].into_iter().flatten()
	}
}

/// Everything entered together with a dropped record's row: its split, and
/// the entry on the other side of its transfer.
struct Together<'a> {
	tops: BTreeSet<&'a TransactionId>,
	/// `None` when one of them can't be told.
	lines: Option<Vec<Line<'a>>>,
}

fn entries<'a>(file: &File<'a>, dropped: &'a [CardMove]) -> Vec<Together<'a>> {
	let mut entries: Vec<Together> = Vec::new();
	for record in dropped {
		let Some(row) = file.row(&record.transaction) else {
			continue;
		};
		let line = file.was(record, row);
		let mut entry = Together {
			tops: match &line {
				Some(line) => line.sides().map(top_of).collect(),
				None => [Some(row), file.leg(row)]
					.into_iter()
					.flatten()
					.map(top_of)
					.collect(),
			},
			lines: line.map(|line| vec![line]),
		};
		let (same, others) = entries
			.into_iter()
			.partition::<Vec<_>, _>(|other| !other.tops.is_disjoint(&entry.tops));
		entries = others;
		for other in same {
			entry.tops.extend(other.tops);
			entry.lines = entry.lines.zip(other.lines).map(|(mut all, more)| {
				all.extend(more);
				all
			});
		}
		entries.push(entry);
	}
	entries
}

/// An entry whose rows are back in `before` as they were.
struct Entry {
	/// The card its first row was on.
	account: AccountId,
	rows: BTreeSet<TransactionId>,
}

impl<'a> Together<'a> {
	/// `None`, with `before` as it was, when the file can't tell what the
	/// entry was.
	fn put_back(self, file: &File<'a>, before: &mut BudgetData) -> Option<Entry> {
		let lines = self.lines?;
		let ours: BTreeSet<&TransactionId> = lines
			.iter()
			.flat_map(Line::sides)
			.map(|row| &row.id)
			.collect();
		let mut entry = Entry {
			account: lines.first()?.record.account.clone(),
			rows: BTreeSet::new(),
		};
		let mut new = BTreeSet::new();
		let mut splits = Vec::new();
		for top in &self.tops {
			let card_side = lines.iter().find(|line| top_of(line.row) == *top);
			let was_split = lines
				.iter()
				.flat_map(Line::sides)
				.any(|row| row.id != **top && top_of(row) == *top);
			let top = file.row(top)?;
			if was_split {
				splits.push(Transaction {
					account: card_side
						.map_or(&top.account, |line| &line.record.account)
						.clone(),
					category: None,
					transfer: None,
					split: SplitRole::Parent,
					tombstone: false,
					..top.clone()
				});
			}
			for row in [top]
				.into_iter()
				.chain(file.lines.get(&top.id).into_iter().flatten().copied())
			{
				entry.rows.insert(row.id.clone());
				let leg = file.leg(row);
				if !ours.contains(&row.id)
					&& let Some((kept, record)) = [Some(row), leg]
						.into_iter()
						.flatten()
						.find_map(|row| Some((row, file.data.card_moves.get(&row.id)?)))
				{
					if alive(file.data, kept) && !accounts_for(file.data, record, kept) {
						return None;
					}
					continue;
				}
				let may_be_older = was_split && row.id != top.id && !ours.contains(&row.id);
				if may_be_older
					&& [Some(row), leg].into_iter().flatten().any(|row| {
						file.is_on_card(row)
							&& (card_side.is_some()
								|| lines.iter().all(|line| line.record.account != row.account))
					}) {
					return None;
				}
				new.insert(row.id.clone());
				if let Some(leg) = leg {
					entry.rows.insert(leg.id.clone());
					if !file.data.card_moves.contains_key(&leg.id) {
						new.insert(leg.id.clone());
					}
				}
			}
		}
		for id in &new {
			before.transactions.remove(id);
		}
		for split in splits {
			before.transactions.insert(split.id.clone(), split);
		}
		for line in &lines {
			entry.rows.extend(line.sides().map(|row| row.id.clone()));
			for row in line.as_it_was() {
				before.transactions.insert(row.id.clone(), row);
			}
			before
				.card_moves
				.insert(line.row.id.clone(), line.record.clone());
		}
		Some(entry)
	}
}

impl Line<'_> {
	fn as_it_was(&self) -> Vec<Transaction> {
		let Line { record, row, leg } = self;
		let own = |row: &Transaction| Transaction {
			tombstone: false,
			split: match &row.split {
				line @ SplitRole::Child { .. } => line.clone(),
				_ => SplitRole::None,
			},
			..row.clone()
		};
		let Some(leg) = leg else {
			return vec![Transaction {
				account: record.account.clone(),
				category: record.other.clone(),
				transfer: None,
				// Income, when its budget came from To Budget.
				starting_balance: record.other.is_none(),
				..own(row)
			}];
		};
		// Actual leaves the amount of the side it deletes alone.
		let amount = if leg.tombstone && !row.tombstone {
			leg.amount.checked_neg().unwrap_or(row.amount)
		} else {
			row.amount
		};
		let was_turned_round = record.other_account.is_some()
			&& ((record.amount < Money::ZERO && amount > Money::ZERO)
				|| (record.amount > Money::ZERO && amount <= Money::ZERO));
		let amount = if was_turned_round {
			record.amount
		} else {
			amount
		};
		vec![
			Transaction {
				account: record.account.clone(),
				amount,
				category: None,
				transfer: Some(leg.id.clone()),
				starting_balance: false,
				..own(row)
			},
			Transaction {
				account: record
					.other_account
					.clone()
					.unwrap_or_else(|| leg.account.clone()),
				amount: amount.checked_neg().unwrap_or(leg.amount),
				category: None,
				transfer: Some(row.id.clone()),
				..own(leg)
			},
		]
	}
}

fn top_of(row: &Transaction) -> &TransactionId {
	match &row.split {
		SplitRole::Child { parent } => parent,
		_ => &row.id,
	}
}

/// Whether a line that kept its record is as that record has it. Otherwise it
/// may have taken over the amount of one that is gone, and nothing says how
/// much of it is new.
fn accounts_for(data: &BudgetData, record: &CardMove, line: &Transaction) -> bool {
	let moved = record
		.amount
		.checked_abs()
		.and_then(|amount| amount.checked_add(record.owed));
	let other = record.other.as_ref().and_then(|id| live(data, id));
	let filed = line.category.as_ref().and_then(|id| live(data, id));
	let is_in_its_own = other.is_some() && other == live(data, &record.envelope);
	if is_in_its_own && record.amount == Money::ZERO && line.transfer.is_none() {
		return line.account == record.account && other == filed;
	}
	line.account == record.account
		&& moved.ok() == line.amount.checked_abs().ok()
		&& (other.is_none() || line.transfer.is_some() || other == filed)
}

fn change(data: &BudgetData, before: &BudgetData, entry: &Entry) -> CardRowChange {
	let on_cards: Vec<&Transaction> = entry
		.rows
		.iter()
		.filter_map(|id| data.transactions.get(id))
		.filter(|row| row.split != SplitRole::Parent && alive(data, row))
		.filter(|row| data.stored_value_card(&row.account).is_some())
		.collect();
	if on_cards.is_empty() {
		return CardRowChange::Gone;
	}
	let moved_to: BTreeSet<&AccountId> = on_cards
		.into_iter()
		.filter(|row| {
			before
				.transactions
				.get(&row.id)
				.is_none_or(|was| was.account != row.account)
		})
		.map(|row| &row.account)
		.collect();
	match moved_to.into_iter().collect::<Vec<_>>()[..] {
		[account] if *account != entry.account => CardRowChange::MovedTo(account.clone()),
		_ => CardRowChange::Changed,
	}
}

fn hidden(data: &BudgetData, to_move: &BudgetMoved) -> Vec<CategoryId> {
	[&to_move.from, &to_move.to]
		.into_iter()
		.filter_map(|envelope| match envelope {
			Envelope::Category(id) if !is_usable(data, id) => Some(id.clone()),
			_ => None,
		})
		.collect()
}

/// What `steps` come to in each month, in the order the rule reached it: one
/// move from each envelope left with too much to one left short.
fn net(steps: &[&SetAside]) -> Result<Vec<BudgetMoved>, CoreError> {
	let mut months: Vec<(YearMonth, BTreeMap<Option<CategoryId>, Money>)> = Vec::new();
	for step in steps {
		let index = months
			.iter()
			.position(|(month, _)| *month == step.month)
			.unwrap_or_else(|| {
				months.push((step.month, BTreeMap::new()));
				months.len() - 1
			});
		let nets = &mut months[index].1;
		for (envelope, amount) in [
			(&step.from, step.amount.checked_neg()?),
			(&step.to, step.amount),
		] {
			let id = match envelope {
				Envelope::ToBudget => None,
				Envelope::Category(id) => Some(id.clone()),
			};
			let net = nets.entry(id).or_insert(Money::ZERO);
			*net = net.checked_add(amount)?;
		}
	}
	let mut moves = Vec::new();
	for (month, nets) in months {
		let (mut over, mut short): (Vec<_>, Vec<_>) = nets
			.into_iter()
			.filter(|(_, net)| *net != Money::ZERO)
			.partition(|(_, net)| *net < Money::ZERO);
		while let (Some((from, left)), Some((to, needs))) = (over.last_mut(), short.last_mut()) {
			let amount = left.checked_abs()?.min(*needs);
			moves.push(BudgetMoved {
				month,
				from: place(from.clone()),
				to: place(to.clone()),
				amount,
			});
			*left = left.checked_add(amount)?;
			*needs = needs.checked_sub(amount)?;
			let (from_done, to_done) = (*left == Money::ZERO, *needs == Money::ZERO);
			if from_done {
				over.pop();
			}
			if to_done {
				short.pop();
			}
		}
	}
	Ok(moves)
}
