use std::collections::BTreeSet;
use std::sync::Arc;

use veritas_domain::{
	BudgetData, CancelToken, Change, CivilDate, CoreError, EntityRef, LocalTime, Pass,
	ReadOnlyReason, Row, SecretChange, Store, StoreTransaction, TransactionId, ValueUpdates,
};

use crate::lock::WriterLock;
use veritas_engine::{Envelope, EnvelopeSheet};

use crate::snapshot::SnapshotReason;
use crate::undo_name::UndoName;

/// A user action. `plan` validates against the loaded budget and returns the
/// rows that should exist afterwards, without touching anything.
pub trait Command {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError>;

	/// Commands that read Actual's envelope sheet say so, and the session plans
	/// them with its cached sheet through `plan_with_sheet`.
	fn reads_sheet(&self) -> bool {
		false
	}

	fn plan_with_sheet(
		&self,
		data: &BudgetData,
		_sheet: &EnvelopeSheet,
	) -> Result<Vec<Row>, CoreError> {
		self.plan(data)
	}

	/// Bulk edits and rule applies return a reason, and the session snapshots
	/// the budget before running them.
	fn snapshot_first(&self) -> Option<SnapshotReason> {
		None
	}

	/// `snapshot_first` for a command whose answer depends on the budget.
	fn snapshot_first_in(&self, _data: &BudgetData) -> Option<SnapshotReason> {
		self.snapshot_first()
	}

	/// Saving, ending or resuming an auto-post bill clears `metadata.json`'s
	/// `lastScheduleRun` once it commits, outside undo, so the schedule
	/// service runs again today (`allowAutoPostingToRunAgainToday`).
	fn clears_schedule_run(&self, _data: &BudgetData, _today: CivilDate) -> bool {
		false
	}

	/// Where the person said a card's load from their own money was budgeted
	/// (docs/finance/wallet.md GC-2.4). `None` when nothing asked.
	fn load_source(&self) -> Option<Envelope> {
		None
	}

	/// What the Edit menu calls this command's undo step, read against the
	/// budget before the command runs. A command with no name is still
	/// undone; the menu then reads plain "Undo".
	fn undo_name(&self, _data: &BudgetData) -> Option<UndoName> {
		None
	}

	/// What can stop this command and hears how many rows it has gone over.
	/// `None` for one that takes no time.
	fn cancel(&self) -> Option<&CancelToken> {
		None
	}

	/// Whether this carries on the change before it, as text saved while a
	/// person is still writing does, so the two undo as one step.
	fn continues_last_step(&self) -> bool {
		false
	}
}

impl<F> Command for F
where
	F: Fn(&BudgetData) -> Result<Vec<Row>, CoreError>,
{
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		self(data)
	}
}

/// Whether a commit is an undo step, and what the Edit menu calls it. Only
/// what the user did is a step: work the budget does on its own, such as the
/// daily schedule service, leaves the undo and redo stacks and both names as
/// they are, as Actual runs it outside `undoable`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Undo {
	Step(Option<UndoName>),
	/// Joins the step before it when that step has this name and changed the
	/// same rows. Otherwise it's a step of its own.
	Continue(UndoName),
	Outside,
}

/// Rows planned before the session runs them, as one named undo step.
pub struct PlannedRows {
	pub name: UndoName,
	pub rows: Vec<Row>,
}

impl Command for PlannedRows {
	fn plan(&self, _: &BudgetData) -> Result<Vec<Row>, CoreError> {
		Ok(self.rows.clone())
	}

	fn undo_name(&self, _: &BudgetData) -> Option<UndoName> {
		Some(self.name)
	}
}

/// What a commit changed. `everything` is set when the whole budget was
/// reloaded, after a restore for example, and every view should refetch.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ChangeSet {
	pub entities: BTreeSet<EntityRef>,
	pub everything: bool,
}

impl ChangeSet {
	fn of(changes: &[Change]) -> Self {
		ChangeSet {
			entities: changes.iter().map(Change::entity).collect(),
			everything: false,
		}
	}

	/// A commit's changes, plus the derived value-update rows (VAL-3) it
	/// added, removed or moved, which views refetch like any row.
	fn of_commit(commit: &Commit) -> Self {
		let mut set = ChangeSet::of(&commit.changes);
		set.entities
			.extend(commit.derived.iter().cloned().map(EntityRef::Transaction));
		set
	}

	fn with_secrets(mut self, secrets: &[SecretChange]) -> Self {
		self.entities.extend(
			secrets
				.iter()
				.map(|change| EntityRef::Card(change.card.clone())),
		);
		self
	}

	pub fn everything() -> Self {
		ChangeSet {
			entities: BTreeSet::new(),
			everything: true,
		}
	}

	pub fn is_empty(&self) -> bool {
		!self.everything && self.entities.is_empty()
	}
}

pub trait ChangeListener: Send + Sync {
	fn changed(&self, changes: &ChangeSet);
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Subscription(u64);

/// The subscribers to one budget. They outlive any one bus, so they carry
/// over when the session reopens the budget.
#[derive(Default)]
pub struct Listeners {
	entries: Vec<(Subscription, Arc<dyn ChangeListener>)>,
	next: u64,
}

impl Listeners {
	pub fn subscribe(&mut self, listener: Arc<dyn ChangeListener>) -> Subscription {
		let subscription = Subscription(self.next);
		self.next += 1;
		self.entries.push((subscription, listener));
		subscription
	}

	pub fn unsubscribe(&mut self, subscription: Subscription) {
		self.entries.retain(|(id, _)| *id != subscription);
	}

	pub fn notify(&self, changed: &ChangeSet) {
		if changed.is_empty() {
			return;
		}
		for (_, listener) in &self.entries {
			listener.changed(changed);
		}
	}
}

/// What a bus may do. Writing takes the budget's lock, so only the process
/// that holds it can build a writable bus.
pub enum Permit<'a> {
	Write(&'a WriterLock),
	ReadOnly(ReadOnlyReason),
}

/// Applies commands to memory and storage together, keeps unlimited undo and
/// redo, and tells subscribers which rows changed after every commit.
pub struct CommandBus<S: Store> {
	data: BudgetData,
	store: S,
	read_only: Option<ReadOnlyReason>,
	undo: Vec<Step>,
	redo: Vec<Step>,
	listeners: Listeners,
	today: Option<CivilDate>,
}

/// One undo step: every change one command made, and what it is called.
struct Step {
	name: Option<UndoName>,
	changes: Vec<Change>,
	/// Still encrypted, and only ever in memory (WAL-6.2).
	secrets: Vec<SecretChange>,
}

#[expect(
	clippy::large_enum_variant,
	reason = "lives only while one command is applied"
)]
enum Intent<'a> {
	Put(Row),
	Undo(&'a Change),
	Redo(&'a Change),
}

impl Intent<'_> {
	fn against(self, data: &BudgetData) -> Option<Change> {
		match self {
			Intent::Put(row) => Some(Change::put(data, row)),
			Intent::Undo(change) => change.undo(data),
			Intent::Redo(change) => Some(change.redo(data)),
		}
	}
}

impl<S: Store> CommandBus<S> {
	pub fn new(data: BudgetData, store: S, permit: Permit<'_>) -> Self {
		CommandBus::with_listeners(data, store, permit, Listeners::default())
	}

	pub fn with_listeners(
		data: BudgetData,
		store: S,
		permit: Permit<'_>,
		listeners: Listeners,
	) -> Self {
		CommandBus {
			data,
			store,
			read_only: match permit {
				Permit::Write(_) => None,
				Permit::ReadOnly(reason) => Some(reason),
			},
			undo: Vec::new(),
			redo: Vec::new(),
			listeners,
			today: None,
		}
	}

	/// The day a row a bill's rule links is counted as of (LN-5.10). Until it
	/// is set, each row counts as of its own date.
	pub fn set_today(&mut self, today: CivilDate) {
		self.today = Some(today);
	}

	pub fn set_local_time(&mut self, time: LocalTime) {
		self.data.local_time = time;
	}

	/// Closes the store and hands back the subscribers.
	pub fn into_listeners(self) -> Listeners {
		self.listeners
	}

	pub fn listeners(&self) -> &Listeners {
		&self.listeners
	}

	/// The budget with its derived value-update rows materialized (VAL-3),
	/// which every read sees and no command may write.
	pub fn data(&self) -> &BudgetData {
		&self.data
	}

	pub fn store(&self) -> &S {
		&self.store
	}

	pub fn store_mut(&mut self) -> &mut S {
		&mut self.store
	}

	pub fn read_only(&self) -> Option<ReadOnlyReason> {
		self.read_only
	}

	/// Stops all writes, for example when a background check finds damage.
	/// There is no way back without reopening with the lock.
	pub fn make_read_only(&mut self, reason: ReadOnlyReason) {
		self.read_only = Some(reason);
	}

	pub fn can_undo(&self) -> bool {
		!self.undo.is_empty()
	}

	pub fn can_redo(&self) -> bool {
		!self.redo.is_empty()
	}

	/// The name of the step `undo` would undo, `None` when there is no step
	/// or it has no name.
	pub fn undo_name(&self) -> Option<UndoName> {
		self.undo.last().and_then(|step| step.name)
	}

	pub fn redo_name(&self) -> Option<UndoName> {
		self.redo.last().and_then(|step| step.name)
	}

	pub fn perform<C: Command + ?Sized>(&mut self, command: &C) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		let name = command.undo_name(&self.data);
		let rows = command.plan(&self.data)?;
		self.perform_rows(name, rows)
	}

	/// Writes rows a command already planned, as one transaction and one undo
	/// step called `name`.
	pub fn perform_rows(
		&mut self,
		name: Option<UndoName>,
		rows: Vec<Row>,
	) -> Result<ChangeSet, CoreError> {
		self.perform_rows_then(Undo::Step(name), rows, |_, _| Ok(Vec::new()))
	}

	/// Like `perform_rows`, then asks `follow` for more rows given the budget
	/// with `rows` applied, and writes those in the same transaction. Goals
	/// use it to record being reached by the edit that reached them.
	pub fn perform_rows_then(
		&mut self,
		undo: Undo,
		mut rows: Vec<Row>,
		follow: impl FnOnce(&BudgetData, &ChangeSet) -> Result<Vec<Row>, CoreError>,
	) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		crate::bills::add_followed(&self.data, &mut rows, self.today)?;
		crate::interest::add_followed(&self.data, &mut rows, self.today)?;
		self.perform_with_secrets(undo, rows, Vec::new(), &CancelToken::default(), follow)
	}

	/// `perform_rows_then` for rows that already hold what follows for their
	/// bills, with a card's encrypted number and PIN written in the same
	/// transaction and undo step.
	pub(crate) fn perform_with_secrets(
		&mut self,
		undo: Undo,
		rows: Vec<Row>,
		secrets: Vec<SecretChange>,
		cancel: &CancelToken,
		follow: impl FnOnce(&BudgetData, &ChangeSet) -> Result<Vec<Row>, CoreError>,
	) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		for row in &rows {
			if let Row::Rule(rule) = row
				&& !rule.tombstone
				&& self.data.rules.get(&rule.id) != Some(rule)
			{
				veritas_rules::actual_loads(rule)?;
			}
		}
		let commit = transact_then(
			&mut self.data,
			&mut self.store,
			rows.into_iter().map(Intent::Put),
			&secrets,
			cancel,
			|data, changes| {
				let follow_rows = follow(data, &ChangeSet::of(changes))?;
				Ok(follow_rows.into_iter().map(Intent::Put).collect())
			},
		)?;
		if commit.changes.is_empty() && secrets.is_empty() {
			return Ok(ChangeSet::default());
		}
		let changed = ChangeSet::of_commit(&commit).with_secrets(&secrets);
		match undo {
			Undo::Step(name) => self.push_step(name, commit.changes, secrets),
			Undo::Continue(name) => match self.undo.last_mut() {
				Some(last)
					if last.name == Some(name)
						&& ChangeSet::of(&last.changes) == ChangeSet::of(&commit.changes) =>
				{
					last.changes.extend(commit.changes);
					last.secrets.extend(secrets);
					self.redo.clear();
				}
				_ => self.push_step(Some(name), commit.changes, secrets),
			},
			Undo::Outside => {}
		}
		self.notify(&changed);
		Ok(changed)
	}

	fn push_step(
		&mut self,
		name: Option<UndoName>,
		changes: Vec<Change>,
		secrets: Vec<SecretChange>,
	) {
		self.undo.push(Step {
			name,
			changes,
			secrets,
		});
		self.redo.clear();
	}

	/// Writes rows as one transaction that is not an undo step, for settings
	/// a dismissed sheet records (MIG-1.8). The undo and redo stacks are left
	/// as they are.
	pub fn perform_rows_outside_undo(&mut self, rows: Vec<Row>) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		let commit = transact(
			&mut self.data,
			&mut self.store,
			rows.into_iter().map(Intent::Put),
			&[],
		)?;
		let changed = ChangeSet::of_commit(&commit);
		self.notify(&changed);
		Ok(changed)
	}

	pub fn undo(&mut self) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		let Some(step) = self.undo.pop() else {
			return Ok(ChangeSet::default());
		};
		let secrets: Vec<SecretChange> = step
			.secrets
			.iter()
			.rev()
			.map(SecretChange::inverted)
			.collect();
		match transact(
			&mut self.data,
			&mut self.store,
			step.changes.iter().rev().map(Intent::Undo),
			&secrets,
		) {
			Ok(commit) => {
				let changed = ChangeSet::of_commit(&commit).with_secrets(&secrets);
				self.redo.push(step);
				self.notify(&changed);
				Ok(changed)
			}
			Err(error) => {
				self.undo.push(step);
				Err(error)
			}
		}
	}

	pub fn redo(&mut self) -> Result<ChangeSet, CoreError> {
		self.ensure_writable()?;
		let Some(step) = self.redo.pop() else {
			return Ok(ChangeSet::default());
		};
		match transact(
			&mut self.data,
			&mut self.store,
			step.changes.iter().map(Intent::Redo),
			&step.secrets,
		) {
			Ok(commit) => {
				let changed = ChangeSet::of_commit(&commit).with_secrets(&step.secrets);
				self.undo.push(step);
				self.notify(&changed);
				Ok(changed)
			}
			Err(error) => {
				self.redo.push(step);
				Err(error)
			}
		}
	}

	/// Takes every number and PIN out of undo and redo, once the password they
	/// were encrypted under is gone. A step that did nothing else goes too.
	pub(crate) fn forget_secrets(&mut self) {
		for steps in [&mut self.undo, &mut self.redo] {
			for step in steps.iter_mut() {
				step.secrets.clear();
			}
			steps.retain(|step| !step.changes.is_empty());
		}
	}

	/// Every number and PIN undo and redo can bring back.
	pub(crate) fn secrets(&self) -> impl Iterator<Item = &SecretChange> {
		self.undo
			.iter()
			.chain(&self.redo)
			.flat_map(|step| &step.secrets)
	}

	pub(crate) fn secrets_mut(&mut self) -> impl Iterator<Item = &mut SecretChange> {
		self.undo
			.iter_mut()
			.chain(&mut self.redo)
			.flat_map(|step| &mut step.secrets)
	}

	pub fn subscribe(&mut self, listener: Arc<dyn ChangeListener>) -> Subscription {
		self.listeners.subscribe(listener)
	}

	pub fn unsubscribe(&mut self, subscription: Subscription) {
		self.listeners.unsubscribe(subscription);
	}

	pub(crate) fn ensure_writable(&self) -> Result<(), CoreError> {
		match self.read_only {
			Some(reason) => Err(CoreError::ReadOnly(reason)),
			None => Ok(()),
		}
	}

	fn notify(&self, changed: &ChangeSet) {
		self.listeners.notify(changed);
	}
}

/// What one commit wrote, and the derived rows it moved in memory.
struct Commit {
	changes: Vec<Change>,
	derived: Vec<TransactionId>,
}

pub use veritas_domain::VALUE_UPDATE_IS_DERIVED;

/// VAL-3.9's refusal for a write to `id`, when it is a derived value-update
/// row. The bus and the proposal card (PROP-3.9) both ask this.
pub fn derived_value_update(data: &BudgetData, id: &TransactionId) -> Option<&'static str> {
	data.value_updates
		.contains_key(id)
		.then_some(VALUE_UPDATE_IS_DERIVED)
}

/// Each change is built against memory as it stands, written to storage, then
/// applied to memory. Any failure puts memory back exactly as it was.
fn transact<'a, S: Store>(
	data: &mut BudgetData,
	store: &mut S,
	intents: impl IntoIterator<Item = Intent<'a>>,
	secrets: &[SecretChange],
) -> Result<Commit, CoreError> {
	transact_then(
		data,
		store,
		intents,
		secrets,
		&CancelToken::default(),
		|_, _| Ok(Vec::new()),
	)
}

/// After the writes, the derived value-update rows are worked out from the
/// result; a budget they can't be derived for (a sum that overflows) is
/// refused before anything commits. Only after the commit does memory take
/// the new derived rows, which storage never holds.
fn transact_then<'a, S: Store>(
	data: &mut BudgetData,
	store: &mut S,
	intents: impl IntoIterator<Item = Intent<'a>>,
	secrets: &[SecretChange],
	cancel: &CancelToken,
	follow: impl FnOnce(&BudgetData, &[Change]) -> Result<Vec<Intent<'a>>, CoreError>,
) -> Result<Commit, CoreError> {
	let mut transaction = store.begin()?;
	let mut applied: Vec<Change> = Vec::new();
	let mut write = |data: &mut BudgetData,
	                 applied: &mut Vec<Change>,
	                 intents: Vec<Intent<'a>>,
	                 pass: &mut Pass<'_>|
	 -> Result<(), CoreError> {
		for intent in intents {
			pass.step()?;
			let Some(change) = intent.against(data) else {
				continue;
			};
			if change.is_noop() {
				continue;
			}
			if let EntityRef::Transaction(id) = change.entity()
				&& let Some(refusal) = derived_value_update(data, &id)
			{
				return Err(CoreError::Invalid(refusal.to_owned()));
			}
			transaction.apply(&change)?;
			change.apply(data);
			applied.push(change);
		}
		Ok(())
	};
	let intents: Vec<Intent<'a>> = intents.into_iter().collect();
	let mut pass = cancel.last_pass(intents.len());
	let written = write(data, &mut applied, intents, &mut pass)
		.and_then(|()| follow(data, &applied))
		.and_then(|more| write(data, &mut applied, more, &mut pass))
		.and_then(|()| pass.finish())
		.and_then(|()| {
			if moves_values(&applied) {
				ValueUpdates::plan(data).map(Some)
			} else {
				Ok(None)
			}
		});
	let written = written.and_then(|updates| {
		for change in secrets {
			transaction.apply_secret(change)?;
		}
		Ok(updates)
	});
	let updates = match written {
		Ok(updates) => updates,
		Err(error) => {
			revert(data, &applied);
			// The write already failed; that error is the one worth reporting.
			let _ = transaction.rollback();
			return Err(error);
		}
	};
	if let Err(error) = transaction.commit() {
		revert(data, &applied);
		return Err(error);
	}
	let derived = match updates {
		Some(updates) if !applied.is_empty() => updates.apply(data),
		_ => Vec::new(),
	};
	Ok(Commit {
		changes: applied,
		derived,
	})
}

/// Whether a commit can change any value update (VAL-3.1): they are worked
/// out from transactions, values, and an account's budget placement, kind
/// and transfer payees, so a budget cell, a goal or a setting never moves one.
fn moves_values(applied: &[Change]) -> bool {
	applied.iter().any(|change| {
		matches!(
			change,
			Change::Transaction(_)
				| Change::AssetValuation(_)
				| Change::Account(_)
				| Change::AccountMeta(_)
				| Change::Payee(_)
				| Change::PayeeMapping(_)
		)
	})
}

fn revert(data: &mut BudgetData, applied: &[Change]) {
	for change in applied.iter().rev() {
		change.revert(data);
	}
}
