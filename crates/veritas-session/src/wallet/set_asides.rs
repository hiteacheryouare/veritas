//! GC-2: the budget that moves with a card's rows. It runs in one place, on
//! the rows any command is about to write, so entry, rules, imports, bills and
//! approved suggestions can't differ.
//!
//! A line is a row that isn't split, or one line of a split. A transfer
//! between two cards is one line, never two.

use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	Account, AccountId, BudgetData, Card, CardKind, CardMove, CardMoveRow, CardRow, CategoryId,
	CategoryKind, Change, CivilDate, CoreError, Money, Row, SplitRole, Transaction, TransactionId,
	YearMonth,
};
use veritas_engine::{BudgetEditor, BudgetRange, Envelope, EnvelopeSheet, SheetChange};

use super::cards::{RemovedFace, faces_left_behind};
use crate::transactions::{alive, transfer_account};

/// Who a command's rows come from. Only something a person does brings a
/// put-away card back (GC-7.5).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Origin<'a> {
	/// `source` is where a load from their own money was budgeted, when the
	/// form asked.
	Person {
		source: Option<&'a Envelope>,
	},
	Schedule,
}

/// One budget move made for a card row, for the line that says what moved
/// (GC-2.2).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SetAside {
	pub transaction: TransactionId,
	pub kind: SetAsideKind,
	pub month: YearMonth,
	pub from: Envelope,
	pub to: Envelope,
	pub amount: Money,
	/// The row's own amount without its sign, or the recorded amount of a move
	/// taken back. More than `amount` when the envelope or the card had less to
	/// give, when the money only brought the card back up to 0, or when the
	/// card envelope already held it.
	pub asked: Money,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SetAsideKind {
	Moved,
	/// An earlier move taken back because its row changed or went away.
	TakenBack,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BroughtBack {
	pub account: AccountId,
}

/// What a command does to cards beyond its own rows.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CardEffects {
	/// Every line that was asked to move budget, a move of 0 included, so the
	/// entry can say that nothing moved.
	pub set_asides: Vec<SetAside>,
	pub brought_back: Vec<BroughtBack>,
	pub removed_faces: Vec<RemovedFace>,
}

/// What a command would do to cards, before it's saved.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardPreview {
	pub effects: CardEffects,
	/// Every new row as the rules leave it, a split's lines in their parent.
	pub written: Vec<WrittenRow>,
	/// The month the budget would move in, or today's when none would.
	pub month: YearMonth,
	/// To Budget in that month afterward.
	pub to_budget: Money,
	pub to_budget_short: Option<ToBudgetShort>,
}

/// A row a save would add.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WrittenRow {
	pub transaction: TransactionId,
	pub account: AccountId,
	pub amount: Money,
	/// The envelopes it lands in, each once, with `None` for a part that has
	/// none. A split has one or more, any other row exactly one.
	pub envelopes: Vec<Option<CategoryId>>,
	/// The same without the parts that move to another account and have no envelope.
	pub filed: Vec<Option<CategoryId>>,
	/// What those envelopes take, with the row's sign.
	pub filed_amount: Money,
	/// What the other parts put on each account, below 0 when it comes from there.
	pub moved_to: Vec<(AccountId, Money)>,
}

/// The new rows among `rows`, read from `after`, which has them applied.
pub(crate) fn written_rows(
	before: &BudgetData,
	after: &BudgetData,
	rows: &[Row],
) -> Result<Vec<WrittenRow>, CoreError> {
	let new: BTreeSet<&TransactionId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(row) if !before.transactions.contains_key(&row.id) => Some(&row.id),
			_ => None,
		})
		.collect();
	let new: Vec<&Transaction> = new
		.into_iter()
		.filter_map(|id| after.transactions.get(id))
		.filter(|row| !row.tombstone)
		.collect();
	new.iter()
		.filter(|row| !matches!(row.split, SplitRole::Child { .. }))
		.map(|row| {
			let mut lines: Vec<&&Transaction> = new
				.iter()
				.filter(
					|line| matches!(&line.split, SplitRole::Child { parent } if *parent == row.id),
				)
				.collect();
			lines.sort_by(|a, b| b.sort_order.total_cmp(&a.sort_order));
			let (mut envelopes, mut filed) = (Vec::new(), Vec::new());
			let mut filed_amount = Money::ZERO;
			let mut moved_to = BTreeMap::new();
			for line in if lines.is_empty() { vec![row] } else { lines } {
				if !envelopes.contains(&line.category) {
					envelopes.push(line.category.clone());
				}
				let other = line
					.transfer
					.as_ref()
					.and_then(|id| after.transactions.get(id));
				if let (Some(other), None) = (other, &line.category) {
					let sum = moved_to.entry(other.account.clone()).or_insert(Money::ZERO);
					*sum = sum.checked_sub(line.amount)?;
					continue;
				}
				filed_amount = filed_amount.checked_add(line.amount)?;
				if !filed.contains(&line.category) {
					filed.push(line.category.clone());
				}
			}
			Ok(WrittenRow {
				transaction: row.id.clone(),
				account: row.account.clone(),
				amount: row.amount,
				envelopes,
				filed,
				filed_amount,
				moved_to: moved_to.into_iter().collect(),
			})
		})
		.collect()
}

/// GC-2.2: To Budget below 0 because of the save. Of the months from the move's
/// through this one, the one it leaves lowest.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ToBudgetShort {
	pub month: YearMonth,
	pub to_budget: Money,
}

/// What a line on a card is, for GC-2.4.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Role {
	/// A row with no envelope. It moves nothing until it gets one.
	Unfiled,
	/// A load that isn't the person's own money, or one taken back.
	Income,
	Filed(CategoryId),
	/// The other account and the row on it.
	Transfer(AccountId, TransactionId),
}

impl Role {
	/// Whether the card's follow setting decides if its budget moves. Money in
	/// or out of the card is set aside either way (GC-2.1).
	fn follows(&self) -> bool {
		matches!(self, Role::Filed(_))
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Line {
	account: AccountId,
	date: CivilDate,
	amount: Money,
	role: Role,
}

impl Line {
	/// The row on the other card, when this one is the side of a transfer
	/// that was paid.
	fn sender(&self, id: &TransactionId) -> Option<&TransactionId> {
		match &self.role {
			Role::Transfer(_, leg)
				if self.amount > Money::ZERO || (self.amount == Money::ZERO && leg < id) =>
			{
				Some(leg)
			}
			_ => None,
		}
	}
}

/// A card's side of a line about to run.
struct Side {
	account: AccountId,
	kind: CardKind,
	envelope: Option<CategoryId>,
	follows: bool,
}

/// What a line's row did to the budget before the command.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Past {
	/// It has no record to go by. The records are those of the lines it
	/// replaces on its card.
	New(Vec<CardMove>),
	/// Filed, or a transfer, with no record. It never moves budget (GC-2.6).
	Placed,
	/// The record it goes by, and every one it replaces.
	Recorded(CardMove, Vec<CardMove>),
}

impl Past {
	fn record(&self) -> Option<&CardMove> {
		match self {
			Past::Recorded(record, _) => Some(record),
			_ => None,
		}
	}

	fn replaces(&self) -> &[CardMove] {
		match self {
			Past::Recorded(_, replaces) | Past::New(replaces) => replaces,
			Past::Placed => &[],
		}
	}
}

/// What is left of a taken-back arrival for the lines that replace it.
struct Arrival {
	owed: Money,
	/// The part of a load its card envelope already held (TR-3.1).
	held: Money,
	/// All of it went to what the card owed.
	only_owed: bool,
}

struct Run {
	id: TransactionId,
	line: Line,
	/// What its row, and the other side of its transfer, had moved. Two when
	/// two recorded rows were made into one transfer.
	records: Vec<CardMove>,
	/// Every record it replaces, for what they were owed.
	replaces: Vec<CardMove>,
}

impl Run {
	fn keep(&mut self, records: impl IntoIterator<Item = CardMove>) {
		for record in records {
			if !self.records.contains(&record) {
				self.records.push(record);
			}
		}
	}

	fn replaced(&self) -> impl Iterator<Item = &CardMove> {
		self.records.iter().chain(&self.replaces)
	}

	/// The row, and the other side of its transfer.
	fn rows(&self) -> impl Iterator<Item = &TransactionId> {
		let leg = match &self.line.role {
			Role::Transfer(_, leg) => Some(leg),
			_ => None,
		};
		[Some(&self.id), leg].into_iter().flatten()
	}
}

/// GC-2.4a's `B` for each card: its rows of any date, without the lines that
/// haven't run yet.
struct Balances {
	held: BTreeMap<AccountId, Money>,
	waiting: BTreeSet<TransactionId>,
}

impl Balances {
	fn new(data: &BudgetData, runs: &[Run]) -> Result<Self, CoreError> {
		let waiting: BTreeSet<TransactionId> = runs.iter().flat_map(Run::rows).cloned().collect();
		let mut held: BTreeMap<AccountId, Money> = runs
			.iter()
			.map(|run| &run.line.account)
			.chain(stored_value_cards(data).filter_map(|card| card.account.as_ref()))
			.map(|account| (account.clone(), Money::ZERO))
			.collect();
		for row in data.transactions.values() {
			if row.split == SplitRole::Parent || waiting.contains(&row.id) || !alive(data, row) {
				continue;
			}
			if let Some(held) = held.get_mut(&row.account) {
				*held = held.checked_add(row.amount)?;
			}
		}
		Ok(Balances { held, waiting })
	}

	fn on(&self, account: &AccountId) -> Money {
		self.held.get(account).copied().unwrap_or(Money::ZERO)
	}

	fn has_run(&mut self, data: &BudgetData, run: &Run) -> Result<(), CoreError> {
		for id in run.rows() {
			if !self.waiting.remove(id) {
				continue;
			}
			if let Some(row) = data.transactions.get(id)
				&& let Some(held) = self.held.get_mut(&row.account)
			{
				*held = held.checked_add(row.amount)?;
			}
		}
		Ok(())
	}
}

/// Adds to `rows` what they do to cards, and says what that was, with the
/// copy of the budget it was worked out on. `sheet` is asked for only when a
/// line on a card is written.
pub(crate) fn add_card_effects<'a>(
	data: &BudgetData,
	sheet: impl FnOnce() -> Result<&'a EnvelopeSheet, CoreError>,
	rows: &mut Vec<Row>,
	origin: Origin<'_>,
	today: CivilDate,
) -> Result<(CardEffects, Option<BudgetData>), CoreError> {
	let (gone, removed_faces) = faces_left_behind(data, rows);
	let mut effects = CardEffects::default();
	let mut work = None;
	if concerns_cards(data, rows) {
		let (added, moved, worked_on) = card_effects(data, sheet()?, rows, origin, today)?;
		rows.extend(added);
		effects = moved;
		work = Some(worked_on);
	}
	rows.extend(gone);
	let effects = CardEffects {
		removed_faces,
		..effects
	};
	Ok((effects, work))
}

/// What the card envelopes would give each envelope for the loan principal in
/// `rows`, or already hold for it when it is filed in the card's own (LN-3).
pub(crate) fn given_to_principal(
	data: &BudgetData,
	rows: &[Row],
	today: CivilDate,
) -> Result<BTreeMap<CategoryId, Money>, CoreError> {
	let mut given = BTreeMap::new();
	if !concerns_cards(data, rows) {
		return Ok(given);
	}
	let sheet = EnvelopeSheet::compute(data, today)?;
	let mut rule = Rule::new(data, &sheet, rows, Origin::Person { source: None }, today)?;
	rule.set_asides()?;
	let linked = veritas_rules::LinkedRows::new(data);
	let to_loan: BTreeSet<&TransactionId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(row) => {
				let to = transfer_account(data, row.payee.as_ref())?;
				veritas_rules::is_loan(data, &linked, &to, today)
					.map(|is_loan| is_loan.then_some(&row.id))
					.transpose()
			}
			_ => None,
		})
		.collect::<Result<_, _>>()?;
	let moved = rule.steps.into_iter().filter_map(|step| match step.to {
		Envelope::Category(to) => Some((step.transaction, to, step.amount)),
		Envelope::ToBudget => None,
	});
	for (row, to, amount) in moved.chain(rule.paid_from_own) {
		if to_loan.contains(&row) {
			let sum = given.entry(to).or_insert(Money::ZERO);
			*sum = sum.checked_add(amount)?;
		}
	}
	Ok(given)
}

/// The rows a command's card lines add to `rows`, and what they did.
pub(super) fn card_effects(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	rows: &[Row],
	origin: Origin<'_>,
	today: CivilDate,
) -> Result<(Vec<Row>, CardEffects, BudgetData), CoreError> {
	let mut rule = Rule::new(data, sheet, rows, origin, today)?;
	let mut added = rule.set_asides()?;
	let effects = CardEffects {
		set_asides: std::mem::take(&mut rule.steps),
		brought_back: match origin {
			Origin::Person { .. } => bring_back(data, &rule.work, &mut added),
			Origin::Schedule => Vec::new(),
		},
		removed_faces: Vec::new(),
	};
	Ok((added, effects, rule.work))
}

/// Whether `rows` write a line on a card, or one that was on a card, so that
/// a budget's other rows never pay for the rule.
fn concerns_cards(data: &BudgetData, rows: &[Row]) -> bool {
	let new_cards: BTreeSet<&AccountId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Card(CardRow {
				value: Some(card), ..
			}) if !card.kind.is_face() => card.account.as_ref(),
			_ => None,
		})
		.collect();
	let has_cards = !data.card_moves.is_empty()
		|| !new_cards.is_empty()
		|| data.cards.values().any(|card| !card.kind.is_face());
	if !has_cards {
		return false;
	}
	let on_card = |row: &Transaction| {
		new_cards.contains(&row.account)
			|| card(data, &row.account).is_some()
			|| data.card_moves.contains_key(&row.id)
	};
	let concerns = |row: &Transaction| {
		on_card(row)
			|| row
				.transfer
				.as_ref()
				.and_then(|leg| data.transactions.get(leg))
				.is_some_and(on_card)
	};
	rows.iter().any(|row| match row {
		Row::Transaction(row) => {
			concerns(row) || data.transactions.get(&row.id).is_some_and(concerns)
		}
		_ => false,
	})
}

struct Rule<'a> {
	before: &'a BudgetData,
	/// The budget with the command's rows in it, and each set-aside as it is
	/// made.
	work: BudgetData,
	sheet: EnvelopeSheet,
	origin: Origin<'a>,
	today: CivilDate,
	/// The place of each new row in the command, which is the order an import
	/// or a person gave them.
	entered: BTreeMap<TransactionId, usize>,
	/// Every transaction the command writes.
	written: BTreeSet<TransactionId>,
	/// The lines each split had before the command, from the top.
	split_before: BTreeMap<&'a TransactionId, Vec<&'a Transaction>>,
	/// The arrivals taken back, by their row.
	arrivals: BTreeMap<TransactionId, Arrival>,
	steps: Vec<SetAside>,
	/// How much of each line filed in its card's own envelope the card and the
	/// envelope both had.
	paid_from_own: Vec<(TransactionId, CategoryId, Money)>,
}

impl<'a> Rule<'a> {
	fn new(
		before: &'a BudgetData,
		sheet: &EnvelopeSheet,
		rows: &[Row],
		origin: Origin<'a>,
		today: CivilDate,
	) -> Result<Self, CoreError> {
		let mut work = crate::writes::applied(before, rows);
		// TR-3.5: the row that empties a card as it stops being tracked is
		// still that card's.
		for (id, card) in &before.cards {
			let let_go = card.account.is_some()
				&& work
					.cards
					.get(id)
					.is_some_and(|after| after.account.is_none());
			if let_go {
				work.cards.insert(id.clone(), card.clone());
			}
		}
		let mut entered = BTreeMap::new();
		let mut range = sheet.range().union(BudgetRange::of(&work, today)?);
		for (index, row) in rows.iter().enumerate() {
			let Row::Transaction(row) = row else {
				continue;
			};
			if !before.transactions.contains_key(&row.id) {
				entered.insert(row.id.clone(), index);
			}
			let month = row.date.year_month();
			range = range.union(BudgetRange {
				first: month.min(range.first),
				last: month.min(range.last.max(today.year_month().offset(MONTHS_AHEAD)?)),
			});
		}
		let written: BTreeSet<TransactionId> = rows
			.iter()
			.filter_map(|row| match row {
				Row::Transaction(row) => Some(row.id.clone()),
				_ => None,
			})
			.collect();
		let sheet = brought_up_to(sheet, &work, rows, &written, range, today)?;
		let mut split_before: BTreeMap<&TransactionId, Vec<&Transaction>> = BTreeMap::new();
		for row in before.transactions.values() {
			if let SplitRole::Child { parent } = &row.split {
				split_before.entry(parent).or_default().push(row);
			}
		}
		for lines in split_before.values_mut() {
			lines.sort_by(|a, b| b.sort_order.total_cmp(&a.sort_order));
		}
		Ok(Rule {
			before,
			work,
			sheet,
			origin,
			today,
			entered,
			written,
			split_before,
			arrivals: BTreeMap::new(),
			steps: Vec::new(),
			paid_from_own: Vec::new(),
		})
	}

	fn set_asides(&mut self) -> Result<Vec<Row>, CoreError> {
		let mut take_back: BTreeMap<TransactionId, CardMove> = BTreeMap::new();
		let mut runs: BTreeMap<TransactionId, Run> = BTreeMap::new();
		for id in self.touched() {
			let was = line(self.before, &id);
			let record = record_for(self.before, &id).cloned();
			let past = match (&record, &was) {
				(Some(record), _) => Past::Recorded(record.clone(), Vec::new()),
				(None, Some(was))
					if was.role != Role::Unfiled
						&& !self.leaves_its_envelope(&was.account, &id) =>
				{
					Past::Placed
				}
				(None, Some(_)) => Past::New(Vec::new()),
				(None, None) => self.taken_over(&id),
			};
			let is = line_after(&self.work, &id, past.record());
			if was == is {
				continue;
			}
			if let Some(record) = record {
				take_back.insert(record.transaction.clone(), record);
			}
			if let Some(line) = is.filter(|line| line.role != Role::Unfiled)
				&& past != Past::Placed
			{
				self.add_run(&mut runs, id, line, &past);
			}
		}
		let received: Vec<(TransactionId, TransactionId)> = runs
			.values()
			.filter_map(|run| Some((run.id.clone(), run.line.sender(&run.id)?.clone())))
			.filter(|(_, sender)| runs.contains_key(sender))
			.collect();
		for (id, sender) in received {
			if let Some(run) = runs.remove(&id)
				&& let Some(sender) = runs.get_mut(&sender)
			{
				sender.keep(run.records);
				sender.replaces.extend(run.replaces);
			}
		}
		// GC-2.6: every record is taken back before any line runs, so the
		// order of the edits never matters.
		for record in take_back.values() {
			self.take_back(record)?;
			self.keep_arrival(record)?;
		}
		let mut runs: Vec<Run> = runs.into_values().collect();
		runs.sort_by(|a, b| self.order(a, b));
		let mut records: BTreeMap<TransactionId, Option<CardMove>> =
			take_back.keys().map(|id| (id.clone(), None)).collect();
		let mut balances = Balances::new(&self.work, &runs)?;
		let mut waiting = self.hold_back(&runs)?;
		for run in &runs {
			self.let_in(run, &mut waiting)?;
			if let Some(record) = self.run(run, &balances)? {
				records.insert(record.transaction.clone(), Some(record));
			}
			balances.has_run(&self.work, run)?;
		}
		self.carry_over(&take_back, &records)?;
		self.rows(records)
	}

	/// GC-2.5: a line sees what the earlier ones left, so the rows of later
	/// lines stay out of the envelopes these lines read until their turn.
	/// Returns them as they were.
	fn hold_back(
		&mut self,
		runs: &[Run],
	) -> Result<BTreeMap<TransactionId, Transaction>, CoreError> {
		let mut held = BTreeMap::new();
		if runs.len() < 2 {
			return Ok(held);
		}
		let mut read = BTreeSet::new();
		for run in runs {
			let accounts = match &run.line.role {
				Role::Transfer(other, _) => vec![&run.line.account, other],
				_ => vec![&run.line.account],
			};
			read.extend(
				accounts
					.into_iter()
					.filter_map(|account| self.side(account, &run.records)?.envelope),
			);
			if let Role::Filed(category) = &run.line.role
				&& run.line.amount > Money::ZERO
			{
				read.insert(category.clone());
			}
		}
		for id in runs.iter().flat_map(Run::rows) {
			if let Some(row) = self.work.transactions.get(id)
				&& let Role::Filed(category) = role(&self.work, row)
				&& read.contains(&category)
			{
				held.insert(id.clone(), row.clone());
			}
		}
		for id in held.keys() {
			if let Some(row) = self.work.transactions.get_mut(id) {
				row.category = None;
			}
		}
		self.reread(held.keys().cloned().collect())?;
		Ok(held)
	}

	fn let_in(
		&mut self,
		run: &Run,
		waiting: &mut BTreeMap<TransactionId, Transaction>,
	) -> Result<(), CoreError> {
		let rows: Vec<Transaction> = run.rows().filter_map(|id| waiting.remove(id)).collect();
		let ids = rows.iter().map(|row| row.id.clone()).collect();
		for row in rows {
			self.work.transactions.insert(row.id.clone(), row);
		}
		self.reread(ids)
	}

	fn reread(&mut self, ids: Vec<TransactionId>) -> Result<(), CoreError> {
		if ids.is_empty() {
			return Ok(());
		}
		self.sheet
			.apply(&self.work, SheetChange::Transactions(&ids))
	}

	/// Every line the command may have changed: its rows, which include the
	/// lines of a split it changed, and the other side of their transfers.
	fn touched(&self) -> BTreeSet<TransactionId> {
		let mut ids = self.written.clone();
		let legs: Vec<TransactionId> = [self.before, &self.work]
			.into_iter()
			.flat_map(|data| ids.iter().filter_map(|id| data.transactions.get(id)))
			.filter_map(|row| row.transfer.clone())
			.collect();
		ids.extend(legs);
		ids
	}

	/// GC-2.6: whether `id` is now on a card that uses another envelope than the
	/// card it was on, `was`, so it runs there with or without a record.
	fn leaves_its_envelope(&self, was: &AccountId, id: &TransactionId) -> bool {
		let envelope = |data: &BudgetData, account: &AccountId| {
			card(data, account).and_then(|card| usable_envelope(data, card))
		};
		self.work.transactions.get(id).is_some_and(|row| {
			row.account != *was && envelope(self.before, was) != envelope(&self.work, &row.account)
		})
	}

	/// GC-2.6's Splits: what a line that is new to its card takes over, from
	/// the row it was split out of, the lines it was unsplit from, or the
	/// other side of a transfer that was split and so written again.
	fn taken_over(&self, id: &TransactionId) -> Past {
		let Some(row) = self.work.transactions.get(id) else {
			return Past::New(Vec::new());
		};
		let replaced = row.transfer.iter().flat_map(|leg| {
			self.entry_before(leg)
				.filter_map(|row| self.before.transactions.get(row.transfer.as_ref()?))
				.filter(|far| far.account == row.account)
				.filter(|far| line(&self.work, &far.id).is_none())
		});
		let role = role(&self.work, row);
		let earlier: Vec<(Line, Option<CardMove>)> = self
			.entry_before(id)
			.chain(replaced)
			.filter_map(|row| {
				let line = line(self.before, &row.id)?;
				let record = record_for(self.before, &row.id).cloned();
				let counts = record.is_some() || !self.leaves_its_envelope(&line.account, id);
				(line.role != Role::Unfiled && counts).then_some((line, record))
			})
			.collect();
		let replaces: Vec<CardMove> = earlier
			.iter()
			.filter_map(|(_, record)| record.clone())
			.collect();
		let has_its_sort = earlier
			.iter()
			.any(|(line, _)| line.role.follows() == role.follows());
		let compared: Vec<Option<CardMove>> = earlier
			.into_iter()
			.filter(|(line, _)| !has_its_sort || line.role.follows() == role.follows())
			.map(|(_, record)| record)
			.collect();
		let Some(records) = compared.into_iter().collect::<Option<Vec<CardMove>>>() else {
			return Past::Placed;
		};
		if role.follows() && !has_its_sort {
			return Past::New(replaces);
		}
		let loads = row.amount > Money::ZERO && matches!(role, Role::Transfer(..));
		records
			.iter()
			.find(|record| loads && self.was_a_load(record))
			.or(records.first())
			.cloned()
			.map_or(Past::New(Vec::new()), |record| {
				Past::Recorded(record, replaces)
			})
	}

	/// The rows that `id`'s entry had before the command: its top row, then
	/// its lines.
	fn entry_before(&self, id: &TransactionId) -> impl Iterator<Item = &'a Transaction> {
		let top = match self.work.transactions.get(id).map(|row| &row.split) {
			Some(SplitRole::Child { parent }) => parent,
			_ => id,
		};
		self.before
			.transactions
			.get(top)
			.into_iter()
			.chain(self.split_before.get(top).into_iter().flatten().copied())
	}

	/// A transfer between two cards runs once, as its sender's line. When the
	/// record given here doesn't lead to the sender, the two are joined after
	/// every line has its own.
	fn add_run(
		&self,
		runs: &mut BTreeMap<TransactionId, Run>,
		id: TransactionId,
		line: Line,
		past: &Past,
	) {
		let record = past.record();
		let own = |id: &TransactionId| self.before.card_moves.get(id);
		let sender = line.sender(&id).and_then(|leg| {
			line_after(&self.work, leg, own(leg).or(record)).map(|sender| (leg.clone(), sender))
		});
		let (id, line) = sender.unwrap_or((id, line));
		let recorded = own(&id).cloned();
		let run = runs.entry(id.clone()).or_insert(Run {
			id,
			line,
			records: Vec::new(),
			replaces: Vec::new(),
		});
		run.keep(recorded.into_iter().chain(record.cloned()));
		run.replaces.extend_from_slice(past.replaces());
	}

	/// GC-2.5: by date, then the order the rows were entered. In a split, the
	/// money put on the card comes first, then its lines from the top.
	fn order(&self, a: &Run, b: &Run) -> Ordering {
		let place = |run: &Run| {
			let row = self.work.transactions.get(&run.id);
			let top = row
				.and_then(|row| match &row.split {
					SplitRole::Child { parent } => self.work.transactions.get(parent),
					_ => None,
				})
				.or(row);
			(
				top.map_or(f64::MAX, |top| top.sort_order),
				top.and_then(|top| self.entered.get(&top.id)).copied(),
				row.map_or(0.0, |row| row.sort_order),
			)
		};
		let (a_top, a_entered, a_line) = place(a);
		let (b_top, b_entered, b_line) = place(b);
		a.line
			.date
			.cmp(&b.line.date)
			.then_with(|| match (a_entered, b_entered) {
				(None, None) => a_top.total_cmp(&b_top),
				(Some(a), Some(b)) => a_top.total_cmp(&b_top).then(a.cmp(&b)),
				(a, b) => a.cmp(&b),
			})
			.then_with(|| (b.line.amount > Money::ZERO).cmp(&(a.line.amount > Money::ZERO)))
			.then_with(|| b_line.total_cmp(&a_line))
			.then_with(|| a.id.cmp(&b.id))
	}

	fn take_back(&mut self, record: &CardMove) -> Result<(), CoreError> {
		let envelope = live(&self.work, &record.envelope);
		let other = record
			.other
			.as_ref()
			.and_then(|other| live(&self.work, other));
		let (from, to) = if record.amount > Money::ZERO {
			(envelope, other)
		} else {
			(other, envelope)
		};
		let amount = record.amount.checked_abs()?;
		if from == to || record.amount == Money::ZERO {
			return Ok(());
		}
		self.step(SetAside {
			transaction: record.transaction.clone(),
			kind: SetAsideKind::TakenBack,
			month: record.month,
			from: place(from),
			to: place(to),
			amount,
			asked: amount,
		})
	}

	fn keep_arrival(&mut self, record: &CardMove) -> Result<(), CoreError> {
		let Some(was) = line(self.before, &record.transaction)
			.filter(|was| was.amount > Money::ZERO && was.account == record.account)
		else {
			return Ok(());
		};
		let held = if matches!(was.role, Role::Transfer(..)) {
			was.amount
				.checked_sub(record.owed)?
				.checked_sub(record.amount)?
		} else {
			Money::ZERO
		};
		self.arrivals.insert(
			record.transaction.clone(),
			Arrival {
				owed: record.owed,
				held: held.max(Money::ZERO),
				only_owed: record.owed == was.amount,
			},
		);
		Ok(())
	}

	/// GC-2.4: the part of an arrival of `amount` that only brings the card
	/// back up to 0. A row that runs again on its card keeps what it had, so
	/// purchases made since don't count against it. One that all went to what
	/// the card owed can't say whether it was enough, so what is added to it
	/// is worked out from the balance.
	fn owed(&mut self, run: &Run, amount: Money, balances: &Balances) -> Result<Money, CoreError> {
		let balance = balances.on(&run.line.account);
		let Some(kept) = self.draw(run, amount, |arrival| &mut arrival.owed)? else {
			return owed_on(balance, amount);
		};
		let only_owed = run
			.replaced()
			.filter(|record| record.account == run.line.account)
			.filter_map(|record| self.arrivals.get(&record.transaction))
			.all(|arrival| arrival.only_owed);
		if !only_owed {
			return Ok(kept);
		}
		kept.checked_add(owed_on(
			balance.checked_add(kept)?,
			amount.checked_sub(kept)?,
		)?)
	}

	/// Uses up to `most` of `part` from the arrivals this line replaces, or
	/// `None` when it replaces none on its card.
	fn draw(
		&mut self,
		run: &Run,
		most: Money,
		part: fn(&mut Arrival) -> &mut Money,
	) -> Result<Option<Money>, CoreError> {
		let mut drawn = None;
		for record in run
			.replaced()
			.filter(|record| record.account == run.line.account)
		{
			let Some(arrival) = self.arrivals.get_mut(&record.transaction) else {
				continue;
			};
			let left = part(arrival);
			let so_far = drawn.unwrap_or(Money::ZERO);
			let used = most.checked_sub(so_far)?.min(*left);
			*left = left.checked_sub(used)?;
			drawn = Some(so_far.checked_add(used)?);
		}
		Ok(drawn)
	}

	/// Runs one line and returns its record.
	fn run(&mut self, run: &Run, balances: &Balances) -> Result<Option<CardMove>, CoreError> {
		let line = &run.line;
		let Some(side) = self.side(&line.account, &run.records) else {
			return Ok(None);
		};
		let asked = line.amount.checked_abs()?;
		let month = line.date.year_month();
		if let Role::Transfer(other, leg) = &line.role
			&& let Some(receiver) = self.side(other, &run.records)
			&& line.amount <= Money::ZERO
		{
			return self.run_between_cards(run, &side, &receiver, leg, asked, balances);
		}
		let Some(envelope) = side.envelope.clone() else {
			return Ok(None);
		};
		let own = Envelope::Category(envelope.clone());
		let loads = line.amount > Money::ZERO;
		if !loads && matches!(&line.role, Role::Filed(category) if *category == envelope) {
			let held = self.held_without(&run.id, &envelope, month)?;
			let paid = asked.min(held).min(balances.on(&line.account));
			let paid = (run.id.clone(), envelope.clone(), paid.max(Money::ZERO));
			self.paid_from_own.push(paid);
		}
		if line.role.follows() && !side.follows {
			return Ok(None);
		}
		let owed = if loads {
			self.owed(run, asked, balances)?
		} else {
			Money::ZERO
		};
		let arrives = asked.checked_sub(owed)?;
		let (from, to, amount) = match &line.role {
			Role::Unfiled => return Ok(None),
			Role::Income if loads => (Envelope::ToBudget, own, arrives),
			Role::Transfer(..) if loads => {
				let (from, amount) = self.source(run, &side, &envelope, owed, balances)?;
				(from, own, amount)
			}
			Role::Income | Role::Transfer(..) => {
				let amount = self.can_give(&envelope, month, asked, balances, &run.line.account)?;
				(own, Envelope::ToBudget, amount)
			}
			Role::Filed(category) if *category == envelope => (own.clone(), own, asked),
			Role::Filed(category) if loads => {
				let amount = arrives.min(self.available(category, month)?);
				(Envelope::Category(category.clone()), own, amount)
			}
			Role::Filed(category) => {
				let amount = self.can_give(&envelope, month, asked, balances, &run.line.account)?;
				(own, Envelope::Category(category.clone()), amount)
			}
		};
		self.record(run, None, &envelope, month, owed, from, to, amount)
	}

	fn run_between_cards(
		&mut self,
		run: &Run,
		sender: &Side,
		receiver: &Side,
		leg: &TransactionId,
		asked: Money,
		balances: &Balances,
	) -> Result<Option<CardMove>, CoreError> {
		let month = run.line.date.year_month();
		match (&sender.envelope, &receiver.envelope) {
			(None, None) => Ok(None),
			(Some(from), to) => {
				let amount = self.can_give(from, month, asked, balances, &run.line.account)?;
				let to = to.clone().map_or(Envelope::ToBudget, Envelope::Category);
				self.record(
					run,
					Some(receiver.account.clone()),
					from,
					month,
					Money::ZERO,
					Envelope::Category(from.clone()),
					to,
					amount,
				)
			}
			(None, Some(envelope)) => {
				let received = Run {
					id: leg.clone(),
					line: Line {
						account: receiver.account.clone(),
						amount: asked,
						..run.line.clone()
					},
					records: run.records.clone(),
					replaces: run.replaces.clone(),
				};
				let owed = self.owed(&received, asked, balances)?;
				let (from, amount) = self.source(&received, receiver, envelope, owed, balances)?;
				self.record(
					&received,
					Some(sender.account.clone()),
					envelope,
					month,
					owed,
					from,
					Envelope::Category(envelope.clone()),
					amount,
				)
			}
		}
	}

	#[expect(
		clippy::too_many_arguments,
		reason = "the parts of one record and one move"
	)]
	fn record(
		&mut self,
		run: &Run,
		other_account: Option<AccountId>,
		envelope: &CategoryId,
		month: YearMonth,
		owed: Money,
		from: Envelope,
		to: Envelope,
		amount: Money,
	) -> Result<Option<CardMove>, CoreError> {
		let within = from == to;
		let amount = if within { Money::ZERO } else { amount };
		let own = Envelope::Category(envelope.clone());
		let (signed, other) = if from == own {
			(amount.checked_neg()?, &to)
		} else {
			(amount, &from)
		};
		let record = CardMove {
			transaction: run.id.clone(),
			account: run.line.account.clone(),
			other_account,
			envelope: envelope.clone(),
			other: match other {
				Envelope::Category(category) => Some(category.clone()),
				Envelope::ToBudget => None,
			},
			month,
			amount: signed,
			owed,
		};
		if !within {
			self.step(SetAside {
				transaction: run.id.clone(),
				kind: SetAsideKind::Moved,
				month,
				from,
				to,
				amount,
				asked: run.line.amount.checked_abs()?,
			})?;
		}
		Ok(Some(record))
	}

	/// The card on `account` as this line sees it: a line that stays on its
	/// card keeps the envelope its record names, and runs whether or not
	/// following is on (GC-2.6).
	fn side(&self, account: &AccountId, records: &[CardMove]) -> Option<Side> {
		let current = card(&self.work, account);
		let its_own = records.iter().find(|record| record.account == *account);
		let kept = its_own.map(|record| Some(&record.envelope)).or_else(|| {
			// The receiving card keeps the record only when the card it was
			// loaded from had no envelope.
			records
				.iter()
				.find(|record| record.other_account.as_ref() == Some(account))
				.map(|record| record.other.as_ref().filter(|_| !self.was_a_load(record)))
		});
		match (kept, current) {
			(Some(envelope), current) => Some(Side {
				account: account.clone(),
				kind: current.map_or(CardKind::Transit, |card| card.kind),
				envelope: envelope.and_then(|envelope| live(&self.work, envelope)),
				follows: true,
			}),
			(None, Some(card)) => Some(Side {
				account: account.clone(),
				kind: card.kind,
				envelope: usable_envelope(&self.work, card),
				follows: card.follows_purchases,
			}),
			(None, None) => None,
		}
	}

	/// Where a load from the person's own money moves its budget from, and how
	/// much: what they picked, else what the record says, else GC-2.4a's No
	/// picker.
	fn source(
		&mut self,
		run: &Run,
		side: &Side,
		envelope: &CategoryId,
		owed: Money,
		balances: &Balances,
	) -> Result<(Envelope, Money), CoreError> {
		let arrives = run.line.amount.checked_sub(owed)?;
		if let Origin::Person {
			source: Some(picked),
		} = self.origin
		{
			return Ok((picked.clone(), arrives));
		}
		if let Some(record) = run.records.iter().find(|record| self.was_a_load(record)) {
			let recorded = match &record.other {
				None => Some(Envelope::ToBudget),
				Some(other) => live(&self.work, other).map(Envelope::Category),
			};
			// The envelope held some of it, so nobody picked To Budget for all
			// of it.
			let worked_out = side.kind == CardKind::Transit
				&& match &recorded {
					Some(Envelope::Category(other)) => other == envelope,
					_ => self
						.arrivals
						.get(&record.transaction)
						.is_some_and(|arrival| arrival.held > Money::ZERO),
				};
			if let Some(recorded) = recorded.filter(|_| !worked_out) {
				return Ok((recorded, arrives));
			}
		}
		if side.kind != CardKind::Transit {
			return Ok((Envelope::ToBudget, arrives));
		}
		let still_its_envelope = card(&self.work, &side.account)
			.and_then(|card| live(&self.work, card.envelope.as_ref()?))
			.is_some_and(|now| now == *envelope);
		let needed = if still_its_envelope {
			let lowest = lowest(
				&self.sheet,
				envelope,
				run.line.date.year_month(),
				self.today,
			)?;
			load_needs(
				&self.work,
				balances,
				Some(&side.account),
				envelope,
				run.line.amount,
				owed,
				lowest,
			)?
		} else {
			let held = self.draw(run, arrives, |arrival| &mut arrival.held)?;
			arrives.checked_sub(held.unwrap_or(Money::ZERO))?
		};
		Ok(if needed == Money::ZERO {
			(Envelope::Category(envelope.clone()), Money::ZERO)
		} else {
			(Envelope::ToBudget, needed)
		})
	}

	/// GC-2.6: a record keeps the envelope it used. When its card has another
	/// one now, what this command left in the old one follows the card there,
	/// and what it took out comes back.
	fn carry_over(
		&mut self,
		old: &BTreeMap<TransactionId, CardMove>,
		new: &BTreeMap<TransactionId, Option<CardMove>>,
	) -> Result<(), CoreError> {
		let mut nets: BTreeMap<(AccountId, CategoryId), (TransactionId, Money)> = BTreeMap::new();
		// Each net names the first row in it, and new rows have random ids.
		let mut rows: Vec<_> = new.iter().collect();
		rows.sort_by_key(|(id, _)| self.entered.get(*id));
		for (id, after) in rows {
			let mut own = BTreeSet::new();
			let mut changes = Vec::new();
			for (record, data, taken_back) in [
				(old.get(id), self.before, true),
				(after.as_ref(), &self.work, false),
			] {
				let Some(record) = record else { continue };
				let envelope = live(&self.work, &record.envelope);
				let other = record
					.other
					.as_ref()
					.and_then(|other| live(&self.work, other));
				let sent = data
					.transactions
					.get(id)
					.map(|row| row.amount)
					.filter(|amount| record.other_account.is_some() && *amount <= Money::ZERO);
				// Within one envelope no budget moved, but between two cards the
				// share of each did.
				let moved = if envelope == other {
					sent.unwrap_or(Money::ZERO)
				} else {
					record.amount
				};
				let moved = if taken_back {
					moved.checked_neg()?
				} else {
					moved
				};
				if let Some(envelope) = envelope {
					let key = (record.account.clone(), envelope);
					own.insert(key.clone());
					changes.push((key, moved));
				}
				if let (Some(_), Some(account), Some(envelope)) =
					(sent, &record.other_account, other)
				{
					changes.push(((account.clone(), envelope), moved.checked_neg()?));
				}
			}
			for key in own {
				let spent = self
					.filed_in(&self.work, id, &key)
					.checked_sub(self.filed_in(self.before, id, &key))?;
				changes.push((key, spent));
			}
			for (key, change) in changes {
				let (_, net) = nets.entry(key).or_insert((id.clone(), Money::ZERO));
				*net = net.checked_add(change)?;
			}
		}
		for ((account, envelope), (transaction, net)) in nets {
			let Some(card) = card(&self.work, &account) else {
				continue;
			};
			let now = place(card.envelope.as_ref().and_then(|id| live(&self.work, id)));
			let was = Envelope::Category(envelope);
			if now == was || net == Money::ZERO {
				continue;
			}
			let amount = net.checked_abs()?;
			let (from, to) = if net > Money::ZERO {
				(was, now)
			} else {
				(now, was)
			};
			self.step(SetAside {
				transaction,
				kind: SetAsideKind::Moved,
				month: self.today.year_month(),
				from,
				to,
				amount,
				asked: amount,
			})?;
		}
		Ok(())
	}

	/// The amount of row `id` while it's on that card and filed in that
	/// envelope.
	fn filed_in(
		&self,
		data: &BudgetData,
		id: &TransactionId,
		(account, envelope): &(AccountId, CategoryId),
	) -> Money {
		data.transactions
			.get(id)
			.filter(|row| row.account == *account)
			.filter(|row| row.split != SplitRole::Parent && alive(data, row))
			.filter(|row| {
				matches!(role(data, row), Role::Filed(category)
					if live(&self.work, &category).as_ref() == Some(envelope))
			})
			.map_or(Money::ZERO, |row| row.amount)
	}

	fn was_a_load(&self, record: &CardMove) -> bool {
		line(self.before, &record.transaction)
			.is_some_and(|was| was.amount > Money::ZERO && matches!(was.role, Role::Transfer(..)))
	}

	/// `min(asked, A, max(0, B))` of GC-2.4.
	fn can_give(
		&self,
		envelope: &CategoryId,
		month: YearMonth,
		asked: Money,
		balances: &Balances,
		account: &AccountId,
	) -> Result<Money, CoreError> {
		let balance = balances.on(account).max(Money::ZERO);
		Ok(asked.min(self.available(envelope, month)?).min(balance))
	}

	/// GC-2.4's `A`: the least the envelope holds from `month` to now.
	fn available(&self, envelope: &CategoryId, month: YearMonth) -> Result<Money, CoreError> {
		Ok(lowest(&self.sheet, envelope, month, self.today)?.max(Money::ZERO))
	}

	/// The least the envelope held from `month` to now before the row `id`.
	fn held_without(
		&mut self,
		id: &TransactionId,
		envelope: &CategoryId,
		month: YearMonth,
	) -> Result<Money, CoreError> {
		let mut file = |category: Option<CategoryId>| {
			let row = self.work.transactions.get_mut(id);
			let was = row.and_then(|row| std::mem::replace(&mut row.category, category));
			self.reread(vec![id.clone()])?;
			Ok::<_, CoreError>((was, lowest(&self.sheet, envelope, month, self.today)?))
		};
		let (category, held) = file(None)?;
		file(category)?;
		Ok(held)
	}

	/// Moves budget in the working copy, and in the sheet the next line reads.
	fn step(&mut self, set_aside: SetAside) -> Result<(), CoreError> {
		if set_aside.from != set_aside.to && set_aside.amount != Money::ZERO {
			let writes = shift(&self.work, &self.sheet, &set_aside)?;
			for cell in crate::writes::rows(&self.work, &writes) {
				if matches!(cell, Row::BudgetCell(_)) {
					Change::put(&self.work, cell).apply(&mut self.work);
				}
			}
			self.sheet
				.apply(&self.work, SheetChange::Month(set_aside.month))?;
		}
		self.steps.push(set_aside);
		Ok(())
	}

	/// The rows to write: each cell as it ends up, one note line for each move
	/// that stands, and the records.
	fn rows(
		&mut self,
		records: BTreeMap<TransactionId, Option<CardMove>>,
	) -> Result<Vec<Row>, CoreError> {
		self.drop_cancelled();
		let mut out = Vec::new();
		let mut noted = BudgetData {
			categories: self.work.categories.clone(),
			notes: self.work.notes.clone(),
			format: self.work.format.clone(),
			..BudgetData::empty(self.work.budget_type)
		};
		let mut months = BTreeSet::new();
		let mut cells = BTreeSet::new();
		for set_aside in &self.steps {
			if set_aside.from == set_aside.to || set_aside.amount == Money::ZERO {
				continue;
			}
			let writes = shift(&noted, &self.sheet, set_aside)?;
			for row in crate::writes::rows(&noted, &writes) {
				if let Row::Note(note) = &row {
					months.insert(note.id.clone());
					Change::put(&noted, row).apply(&mut noted);
				}
			}
			for place in [&set_aside.from, &set_aside.to] {
				if let Envelope::Category(category) = place {
					cells.insert((set_aside.month, category.clone()));
				}
			}
		}
		for key in cells {
			if let Some(cell) = self.work.budget_cells.get(&key) {
				out.push(Row::BudgetCell(cell.clone()));
			}
		}
		for id in months {
			let text = noted.notes.get(&id).cloned().flatten();
			out.push(Row::Note(veritas_domain::Note { id, text }));
		}
		for (transaction, value) in records {
			if self.before.card_moves.get(&transaction) != value.as_ref() {
				out.push(Row::CardMove(CardMoveRow { transaction, value }));
			}
		}
		Ok(out)
	}

	/// A line taken back and run again to the same end wrote nothing.
	fn drop_cancelled(&mut self) {
		let mut index = 0;
		while index < self.steps.len() {
			let a = &self.steps[index];
			let again = (a.kind == SetAsideKind::TakenBack).then(|| {
				self.steps[index + 1..].iter().position(|b| {
					b.kind == SetAsideKind::Moved
						&& a.month == b.month
						&& a.amount == b.amount
						&& a.from == b.to && a.to == b.from
				})
			});
			match again.flatten() {
				Some(offset) => {
					self.steps.remove(index + 1 + offset);
					self.steps.remove(index);
				}
				None => index += 1,
			}
		}
	}
}

/// The least `envelope` holds from `month` to now, which is below 0 when it's
/// overspent.
fn lowest(
	sheet: &EnvelopeSheet,
	envelope: &CategoryId,
	month: YearMonth,
	today: CivilDate,
) -> Result<Money, CoreError> {
	let mut least: Option<Money> = None;
	let last = today.year_month().max(month);
	let mut at = month;
	while at <= last {
		let held = sheet
			.category(at, envelope)
			.map_or(Money::ZERO, |sheet| sheet.balance);
		least = Some(least.map_or(held, |least| least.min(held)));
		at = at.offset(1)?;
	}
	Ok(least.unwrap_or(Money::ZERO))
}

/// How much of `amount` a card holding `balance` needs to get back up to 0.
fn owed_on(balance: Money, amount: Money) -> Result<Money, CoreError> {
	Ok(balance.checked_neg()?.max(Money::ZERO).min(amount))
}

/// TR-3.1's `N`: what a load needs from To Budget so that `envelope`, which
/// holds `lowest`, covers every card that shares it.
fn load_needs(
	data: &BudgetData,
	balances: &Balances,
	account: Option<&AccountId>,
	envelope: &CategoryId,
	amount: Money,
	owed: Money,
	lowest: Money,
) -> Result<Money, CoreError> {
	let before = account.map_or(Money::ZERO, |account| balances.on(account));
	let mut on_cards = before.checked_add(amount)?.max(Money::ZERO);
	for card in stored_value_cards(data) {
		if card.account.as_ref() != account
			&& let Some(other) = &card.account
			&& usable_envelope(data, card).as_ref() == Some(envelope)
		{
			on_cards = on_cards.checked_add(balances.on(other).max(Money::ZERO))?;
		}
	}
	let short = on_cards.checked_sub(lowest)?.max(Money::ZERO);
	Ok(amount.checked_sub(owed)?.min(short))
}

/// What a load of `amount` sets aside in all, and how much of it `envelope`
/// doesn't already hold. `account` is `None` for a card being added.
pub(super) fn load_ahead(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	account: Option<&AccountId>,
	envelope: Option<&CategoryId>,
	amount: Money,
	date: CivilDate,
) -> Result<(Money, Money), CoreError> {
	let balances = Balances::new(data, &[])?;
	let balance = account.map_or(Money::ZERO, |account| balances.on(account));
	let owed = owed_on(balance, amount)?;
	let arrives = amount.checked_sub(owed)?;
	let Some(envelope) = envelope else {
		return Ok((arrives, arrives));
	};
	let lowest = lowest(sheet, envelope, date.year_month(), sheet.today())?;
	let needed = load_needs(data, &balances, account, envelope, amount, owed, lowest)?;
	Ok((arrives, needed))
}

fn stored_value_cards(data: &BudgetData) -> impl Iterator<Item = &Card> {
	data.cards
		.values()
		.filter(|card| !card.kind.is_face() && card.account.is_some())
}

/// How far past today a dated row's month is still budgeted, as Actual's
/// months are (PAR-1).
const MONTHS_AHEAD: i32 = 60;

/// `sheet` for `work`, which is its budget with `rows` in it.
fn brought_up_to(
	sheet: &EnvelopeSheet,
	work: &BudgetData,
	rows: &[Row],
	written: &BTreeSet<TransactionId>,
	range: BudgetRange,
	today: CivilDate,
) -> Result<EnvelopeSheet, CoreError> {
	let structure = rows.iter().any(|row| {
		matches!(
			row,
			Row::Account(_) | Row::Category(_) | Row::CategoryGroup(_) | Row::CategoryMapping(_)
		)
	});
	if structure || sheet.today() != today || sheet.range() != range {
		return EnvelopeSheet::compute_over(work, today, range);
	}
	let mut sheet = sheet.clone();
	let ids: Vec<TransactionId> = written.iter().cloned().collect();
	sheet.apply(work, SheetChange::Transactions(&ids))?;
	let first_month = rows
		.iter()
		.filter_map(|row| match row {
			Row::BudgetCell(cell) => Some(cell.month),
			Row::Hold(hold) => Some(hold.month),
			_ => None,
		})
		.min();
	if let Some(month) = first_month {
		sheet.apply(work, SheetChange::Month(month))?;
	}
	Ok(sheet)
}

fn shift(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	set_aside: &SetAside,
) -> Result<veritas_engine::BudgetWrites, CoreError> {
	let editor = BudgetEditor::new(data, sheet);
	match (&set_aside.from, &set_aside.to) {
		(Envelope::Category(from), to) => {
			editor.move_budget(set_aside.month, set_aside.amount, from, to)
		}
		(Envelope::ToBudget, Envelope::Category(to)) => {
			editor.fund_from_to_budget(set_aside.month, set_aside.amount, to)
		}
		(Envelope::ToBudget, Envelope::ToBudget) => Ok(veritas_engine::BudgetWrites::default()),
	}
}

pub(super) fn place(category: Option<CategoryId>) -> Envelope {
	category.map_or(Envelope::ToBudget, Envelope::Category)
}

/// The envelope `id` names now, through Actual's category mapping, or `None`
/// after a plain delete.
pub(super) fn live(data: &BudgetData, id: &CategoryId) -> Option<CategoryId> {
	let id = data.resolve_category(id).unwrap_or(id);
	data.categories
		.get(id)
		.filter(|category| !category.tombstone)
		.map(|category| category.id.clone())
}

/// A card's envelope when it can take part (GC-2.3): there, not hidden and
/// not archived.
pub(crate) fn usable_envelope(data: &BudgetData, card: &Card) -> Option<CategoryId> {
	live(data, card.envelope.as_ref()?).filter(|id| is_usable(data, id))
}

pub(crate) fn is_usable(data: &BudgetData, id: &CategoryId) -> bool {
	let Some(category) = data.categories.get(id) else {
		return false;
	};
	let group_hidden = data
		.category_groups
		.get(&category.group)
		.is_some_and(|group| group.hidden || group.tombstone);
	let archived = data
		.category_meta
		.get(id)
		.is_some_and(|meta| meta.archived_on.is_some());
	!category.hidden && !group_hidden && !archived
}

fn card<'a>(data: &'a BudgetData, account: &AccountId) -> Option<&'a Card> {
	data.stored_value_card(account)
}

/// `id` as a line on a card, or `None` when it isn't one. A row that has a
/// record is one even after its card stopped tracking its balance (TR-3.5).
fn line(data: &BudgetData, id: &TransactionId) -> Option<Line> {
	line_after(data, id, record_for(data, id))
}

/// The record `id` goes by: its own, or the one a transfer between two cards
/// keeps on its other side.
pub(super) fn record_for<'a>(data: &'a BudgetData, id: &TransactionId) -> Option<&'a CardMove> {
	data.card_moves.get(id).or_else(|| {
		let row = data.transactions.get(id)?;
		data.card_moves
			.get(row.transfer.as_ref()?)
			.filter(|record| record.other_account.as_ref() == Some(&row.account))
	})
}

/// `id` as a line on a card, when it has or takes over `record`.
fn line_after(data: &BudgetData, id: &TransactionId, record: Option<&CardMove>) -> Option<Line> {
	let row = data
		.transactions
		.get(id)
		.filter(|row| row.split != SplitRole::Parent && alive(data, row))?;
	let recorded = record.is_some_and(|record| is_side_of(record, &row.account));
	if !recorded && card(data, &row.account).is_none() {
		return None;
	}
	Some(Line {
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		role: role(data, row),
	})
}

fn is_side_of(record: &CardMove, account: &AccountId) -> bool {
	record.account == *account || record.other_account.as_ref() == Some(account)
}

/// CLS-4 row 2: an opening balance that became one side of a transfer is a
/// transfer.
fn role(data: &BudgetData, row: &Transaction) -> Role {
	let leg = row
		.transfer
		.as_ref()
		.and_then(|leg| data.transactions.get(leg))
		.filter(|leg| alive(data, leg));
	if row.starting_balance && leg.is_none() {
		return Role::Income;
	}
	let other = leg
		.and_then(|leg| Some((data.accounts.get(&leg.account)?, &leg.id)))
		.filter(|(account, _)| !account.off_budget);
	if let Some((account, leg)) = other {
		return Role::Transfer(account.id.clone(), leg.clone());
	}
	let Some(category) = row.category.as_ref().and_then(|id| live(data, id)) else {
		return Role::Unfiled;
	};
	match data.category_kind(&category) {
		CategoryKind::Income => Role::Income,
		_ => Role::Filed(category),
	}
}

/// GC-7.5: a put-away card a person adds a row to, or gives a balance again,
/// opens in the same step.
fn bring_back(data: &BudgetData, work: &BudgetData, added: &mut Vec<Row>) -> Vec<BroughtBack> {
	let mut back = Vec::new();
	for card in work.cards.values().filter(|card| !card.kind.is_face()) {
		let Some(account) = card.account.as_ref() else {
			continue;
		};
		let was_put_away = |data: &BudgetData| {
			data.accounts
				.get(account)
				.is_some_and(|account| account.closed && !account.tombstone)
		};
		if !was_put_away(data) || !was_put_away(work) {
			continue;
		}
		let (before, had) = rows_on(data, account);
		let (after, has) = rows_on(work, account);
		if !(has.iter().any(|id| !had.contains(id))
			|| (after != before && after != Some(Money::ZERO)))
		{
			continue;
		}
		if let Some(open) = work.accounts.get(account) {
			added.push(Row::Account(Account {
				closed: false,
				..open.clone()
			}));
		}
		if card.put_away_on.is_some() {
			added.push(Row::Card(CardRow {
				id: card.id.clone(),
				value: Some(Card {
					put_away_on: None,
					..card.clone()
				}),
			}));
		}
		back.push(BroughtBack {
			account: account.clone(),
		});
	}
	back
}

/// An account's balance and its rows, split lines left out of the rows.
fn rows_on<'a>(
	data: &'a BudgetData,
	account: &AccountId,
) -> (Option<Money>, BTreeSet<&'a TransactionId>) {
	let on_it = || {
		data.transactions
			.values()
			.filter(|row| row.account == *account && alive(data, row))
	};
	let balance = Money::checked_sum(
		on_it()
			.filter(|row| row.split != SplitRole::Parent)
			.map(|row| row.amount),
	);
	let rows = on_it()
		.filter(|row| !matches!(row.split, SplitRole::Child { .. }))
		.map(|row| &row.id)
		.collect();
	(balance.ok(), rows)
}
