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

/// Rows entered together, with the set-asides Actual's edit dropped.
struct Entry {
	account: AccountId,
	rows: BTreeSet<TransactionId>,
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
	let mut before = data.clone();
	let mut work = Work {
		data,
		before: &mut before,
		entries: BTreeMap::new(),
	};
	let mut together: BTreeMap<TransactionId, Vec<&CardMove>> = BTreeMap::new();
	for record in dropped {
		together
			.entry(top_of(data, &record.transaction))
			.or_default()
			.push(record);
	}
	for (top, records) in together {
		work.put_back(top, &records);
	}
	let entries = work.entries;
	let rows: Vec<Row> = entries
		.values()
		.flat_map(|entry| &entry.rows)
		.filter_map(|id| data.transactions.get(id))
		.map(|row| Row::Transaction(row.clone()))
		.collect();
	let sheet = EnvelopeSheet::compute(&before, today)?;
	let (_, effects) = card_effects(&before, &sheet, &rows, Origin::Schedule, today)?;

	let mut steps: BTreeMap<&TransactionId, Vec<&SetAside>> = BTreeMap::new();
	for step in &effects.set_asides {
		let Some((top, _)) = entries
			.iter()
			.find(|(_, entry)| entry.rows.contains(&step.transaction))
		else {
			return Ok(Vec::new());
		};
		steps.entry(top).or_default().push(step);
	}
	let mut edits = Vec::new();
	for (top, steps) in steps {
		let Some(entry) = entries.get(top) else {
			continue;
		};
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

struct Work<'a> {
	data: &'a BudgetData,
	/// `data` with each entry as it was before Actual changed it.
	before: &'a mut BudgetData,
	/// By the top row.
	entries: BTreeMap<TransactionId, Entry>,
}

impl<'a> Work<'a> {
	fn put_back(&mut self, top: TransactionId, records: &[&CardMove]) {
		let Some(first) = records.first() else {
			return;
		};
		let was_split = records.iter().any(|record| record.transaction != top);
		if was_split && !self.lines_are_known(&top, records) {
			return;
		}
		let mut entry = Entry {
			account: first.account.clone(),
			rows: BTreeSet::from([top.clone()]),
		};
		for line in lines_of(self.data, &top) {
			entry.rows.insert(line.id.clone());
			self.forget_if_new(&line.id);
			if let Some(leg) = &line.transfer {
				entry.rows.insert(leg.clone());
				self.forget_if_new(leg);
			}
		}
		if was_split && let Some(row) = self.data.transactions.get(&top) {
			let parent = Transaction {
				account: first.account.clone(),
				category: None,
				transfer: None,
				split: SplitRole::Parent,
				tombstone: false,
				..row.clone()
			};
			self.before.transactions.insert(top.clone(), parent);
		}
		for record in records {
			self.put_back_line(record, &mut entry);
		}
		self.entries.insert(top, entry);
	}

	/// Whether every line still in a split is one of the dropped ones, or has
	/// a record that matches it. Otherwise another line took over this one's
	/// amount, and nothing says how much of it is new.
	fn lines_are_known(&self, top: &TransactionId, records: &[&CardMove]) -> bool {
		lines_of(self.data, top)
			.filter(|line| alive(self.data, line))
			.filter(|line| records.iter().all(|record| record.transaction != line.id))
			.all(|line| {
				self.data
					.card_moves
					.get(&line.id)
					.is_some_and(|record| matches(self.data, record, line))
			})
	}

	fn forget_if_new(&mut self, id: &TransactionId) {
		if !self.data.card_moves.contains_key(id) {
			self.before.transactions.remove(id);
		}
	}

	fn put_back_line(&mut self, record: &CardMove, entry: &mut Entry) {
		let id = &record.transaction;
		let Some(now) = self.data.transactions.get(id) else {
			return;
		};
		entry.rows.insert(id.clone());
		let leg = self.leg_of(record, now);
		let mut was = Transaction {
			account: record.account.clone(),
			category: record.other.clone(),
			transfer: None,
			tombstone: false,
			// Income, when it came from To Budget and isn't a transfer.
			starting_balance: record.other.is_none(),
			split: match &now.split {
				SplitRole::Child { parent } => SplitRole::Child {
					parent: parent.clone(),
				},
				_ => SplitRole::None,
			},
			..now.clone()
		};
		if let Some(leg) = leg {
			was.category = None;
			was.starting_balance = false;
			was.transfer = Some(leg.id.clone());
			// Actual leaves the amount of the side it deleted alone.
			if !now.tombstone
				&& leg.tombstone
				&& let Ok(amount) = leg.amount.checked_neg()
			{
				was.amount = amount;
			}
			self.put_back_leg(&was, leg, record, entry);
		}
		self.before.card_moves.insert(id.clone(), record.clone());
		self.before.transactions.insert(id.clone(), was);
	}

	fn put_back_leg(
		&mut self,
		line: &Transaction,
		leg: &Transaction,
		record: &CardMove,
		entry: &mut Entry,
	) {
		entry.rows.insert(leg.id.clone());
		let written_since = lines_of(self.data, &leg.id)
			.flat_map(|child| [Some(child.id.clone()), child.transfer.clone()])
			.chain([leg.transfer.clone()])
			.flatten()
			.filter(|id| *id != line.id)
			.collect::<Vec<_>>();
		for id in written_since {
			self.forget_if_new(&id);
			entry.rows.insert(id);
		}
		let was = Transaction {
			account: record
				.other_account
				.clone()
				.unwrap_or_else(|| leg.account.clone()),
			amount: line.amount.checked_neg().unwrap_or(leg.amount),
			category: None,
			transfer: Some(line.id.clone()),
			tombstone: false,
			split: match &leg.split {
				SplitRole::Child { parent } => SplitRole::Child {
					parent: parent.clone(),
				},
				_ => SplitRole::None,
			},
			..leg.clone()
		};
		self.before.transactions.insert(leg.id.clone(), was);
	}

	/// The other side of the transfer `row` was. Splitting a side in Actual
	/// deletes the other and clears the split one's link, so the deleted side
	/// is the one that still says so
	/// (`loot-core/src/server/transactions/transfer.ts`, `removeTransfer`).
	fn leg_of(&self, record: &CardMove, row: &Transaction) -> Option<&'a Transaction> {
		row.transfer
			.as_ref()
			.and_then(|leg| self.data.transactions.get(leg))
			.or_else(|| {
				self.data
					.transactions
					.values()
					.find(|leg| leg.tombstone && leg.transfer.as_ref() == Some(&record.transaction))
			})
	}
}

fn top_of(data: &BudgetData, id: &TransactionId) -> TransactionId {
	match data.transactions.get(id).map(|row| &row.split) {
		Some(SplitRole::Child { parent }) => parent.clone(),
		_ => id.clone(),
	}
}

fn lines_of<'a>(
	data: &'a BudgetData,
	top: &'a TransactionId,
) -> impl Iterator<Item = &'a Transaction> {
	data.transactions
		.values()
		.filter(move |row| matches!(&row.split, SplitRole::Child { parent } if parent == top))
}

fn matches(data: &BudgetData, record: &CardMove, line: &Transaction) -> bool {
	let moved = record
		.amount
		.checked_abs()
		.and_then(|amount| amount.checked_add(record.owed));
	let other = record.other.as_ref().and_then(|id| live(data, id));
	let filed = line.category.as_ref().and_then(|id| live(data, id));
	line.account == record.account
		&& moved.ok() == line.amount.checked_abs().ok()
		&& (other.is_none() || other == filed)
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
