//! A made-up household on a real session, for docs/finance/wallet.md's
//! examples. Every name and figure here is invented.

use std::collections::BTreeSet;
use std::sync::Arc;

use chrono::{TimeZone, Utc};
use veritas_domain::{
	Account, AccountId, BudgetData, CardId, CardKind, Category, CategoryGroup, CategoryGroupId,
	CategoryId, CategoryMapping, CivilDate, CoreError, Money, NewAccount, NewAccountKind,
	NewBudget, NumberFormat, Payee, PayeeId, PayeeMapping, Row, SplitRole, Transaction,
	TransactionId, YearMonth,
};
use veritas_engine::Envelope;
use veritas_reports::{Period, classify, net_profit, net_worth, owners_equity};
use veritas_rules::RuleBook;
use veritas_session::transactions::{self, Draft, Line};
use veritas_session::wallet::{
	CardEffects, CardEnvelope, CardLook, CardView, Load, LoadSource, NewCard, NewCardBody,
	WalletCommand, WalletPage, wallet_page,
};
use veritas_session::{Command, Session, SessionOptions};
use veritas_store::WorkingCopy;

use crate::support::TempDir;

pub const CHK: &str = "chk";
pub const VISA: &str = "visa";
pub const GIFT: &str = "gift-cards";

pub type Books = BooksOn<WorkingCopy>;

pub struct BooksOn<B: veritas_session::Backend> {
	pub session: Session<B>,
	pub root: TempDir,
}

pub fn day(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

pub fn ym(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

pub fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

pub fn cat(id: &str) -> CategoryId {
	CategoryId::new(id)
}

pub fn txn(id: &str) -> TransactionId {
	TransactionId::new(id)
}

pub fn card(id: &str) -> CardId {
	CardId::new(id)
}

pub fn look() -> CardLook {
	CardLook {
		design: "coffee".to_owned(),
		..CardLook::default()
	}
}

pub fn options(today: &str) -> SessionOptions {
	let day = day(today);
	SessionOptions {
		clock: Arc::new(move || {
			Utc.with_ymd_and_hms(day.year(), day.month(), day.day(), 12, 0, 0)
				.unwrap()
		}),
		..SessionOptions::default()
	}
}

pub fn draft(account: &AccountId, date: &str, amount: i64, category: Option<&str>) -> Draft {
	Draft {
		id: None,
		account: account.clone(),
		date: day(date),
		amount: cents(amount),
		payee: None,
		category: category.map(cat),
		notes: None,
		cleared: false,
		splits: Vec::new(),
	}
}

pub fn line(amount: i64, category: Option<&str>) -> Line {
	Line {
		id: None,
		amount: cents(amount),
		payee: None,
		category: category.map(cat),
		notes: None,
	}
}

/// CHK with 100,000 from February, and WAL-10's envelopes budgeted then.
pub fn household(today: &str) -> Books {
	let root = TempDir::new("wallet");
	let new = NewBudget {
		name: "Household".to_owned(),
		format: NumberFormat {
			currency: Some("USD".to_owned()),
			style: veritas_domain::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: Vec::new(),
	};
	let session =
		Session::create_budget(&root.path().join("budget"), &new, options(today)).unwrap();
	let mut books = Books { session, root };
	books.write(|data| {
		let income = data
			.category_groups
			.values()
			.find(|group| group.is_income)
			.unwrap()
			.id
			.clone();
		let everyday = CategoryGroupId::new("everyday");
		let mut rows = vec![Row::CategoryGroup(CategoryGroup {
			id: everyday.clone(),
			name: "Everyday spending".to_owned(),
			is_income: false,
			hidden: false,
			sort_order: 1_000_000.0,
			tombstone: false,
		})];
		let envelopes = [
			"groceries",
			"dining",
			"books",
			"bank-fees",
			"fuel",
			"gifts",
			"food",
			"fun",
			"transit",
			"taxes",
			GIFT,
		];
		let categories = envelopes
			.iter()
			.map(|id| (*id, everyday.clone(), false))
			.chain(["presents", "pay"].map(|id| (id, income.clone(), true)));
		for (n, (id, group, is_income)) in categories.enumerate() {
			rows.push(Row::Category(Category {
				id: cat(id),
				name: match id {
					GIFT => "Gift cards".to_owned(),
					id => format!("My {id}"),
				},
				group,
				is_income,
				hidden: false,
				sort_order: n as f64,
				tombstone: false,
			}));
			rows.push(Row::CategoryMapping(CategoryMapping {
				from: cat(id),
				to: cat(id),
			}));
		}
		Ok(rows)
	});
	books.account(CHK, NewAccountKind::Checking);
	books.enter(CHK, "opening", "2027-02-01", 100_000, Some("pay"));
	books.budget("2027-02", "groceries", 59_405);
	books.budget("2027-02", "dining", 20_000);
	books.budget("2027-02", "bank-fees", 595);
	books
}

/// What the budget reads as. Undo keeps an empty row where it had made one,
/// as Actual does: a cell of 0, a blank note, a deleted transaction.
pub fn read_as(data: &BudgetData) -> BudgetData {
	let mut data = data.clone();
	data.budget_cells.retain(|_, cell| {
		cell.budgeted != Money::ZERO || cell.carryover || cell.goal.is_some() || cell.long_goal
	});
	data.notes.retain(|_, note| note.is_some());
	data.transactions.retain(|_, row| !row.tombstone);
	data.loan_payment_parts.retain(|_, row| !row.tombstone);
	data.accounts.retain(|_, row| !row.tombstone);
	data.categories.retain(|_, row| !row.tombstone);
	data.rules.retain(|_, row| !row.tombstone);
	let categories = &data.categories;
	data.category_mapping
		.retain(|_, to| categories.contains_key(to));
	let payees: Vec<PayeeId> = data
		.payees
		.iter()
		.filter(|(_, payee)| payee.tombstone)
		.map(|(id, _)| id.clone())
		.collect();
	for id in payees {
		data.payees.remove(&id);
		data.payee_mapping.remove(&id);
	}
	data
}

/// The parts a card moves are compared one by one first, so a difference says
/// where it is.
pub fn same(now: &BudgetData, then: &BudgetData, what: &str) {
	let (now, then) = (read_as(now), read_as(then));
	assert_eq!(now.budget_cells, then.budget_cells, "{what}: budget cells");
	assert_eq!(now.notes, then.notes, "{what}: notes");
	assert_eq!(now.card_moves, then.card_moves, "{what}: card moves");
	assert_eq!(now.cards, then.cards, "{what}: cards");
	assert_eq!(now.transactions, then.transactions, "{what}: transactions");
	assert!(now == then, "{what}: something else differs");
}

impl<B: veritas_session::Backend> BooksOn<B> {
	pub fn data(&self) -> &BudgetData {
		self.session.data().unwrap()
	}

	/// Runs a command built from the budget as it is.
	pub fn try_write(
		&mut self,
		plan: impl Fn(&BudgetData) -> Result<Vec<Row>, CoreError>,
	) -> Result<(), CoreError> {
		self.preview_then_perform(&plan)
	}

	pub fn write(&mut self, plan: impl Fn(&BudgetData) -> Result<Vec<Row>, CoreError>) {
		self.try_write(plan).unwrap();
	}

	pub fn run(&mut self, command: WalletCommand) {
		self.try_run(command).unwrap();
	}

	pub fn try_run(&mut self, command: WalletCommand) -> Result<(), CoreError> {
		self.preview_then_perform(&command as &dyn Command)
	}

	/// Asks for the preview before every command any of these tests saves. It
	/// has to say what the save then does, or refuse as it does, and leave
	/// everything as it was.
	fn preview_then_perform<C: Command + ?Sized>(&mut self, command: &C) -> Result<(), CoreError> {
		self.session.wait_for_open_check();
		let before = self.data().clone();
		let standing = |books: &Self| {
			(
				books.session.undo_name(),
				books.session.can_undo(),
				books.session.can_redo(),
				books.session.snapshots().unwrap().len(),
				books.session.card_effects().clone(),
			)
		};
		let stood = standing(self);
		let preview = self.session.card_preview(command, self.session.today());
		assert!(*self.data() == before, "a preview writes nothing");
		assert_eq!(standing(self), stood, "a preview leaves no trace");
		// With no move only one month is asked about, so it can't be short above 0.
		let can_be_short = preview.as_ref().is_ok_and(|preview| {
			!preview.effects.set_asides.is_empty() || preview.to_budget < Money::ZERO
		});
		let sheet_before = can_be_short.then(|| self.sheet());
		let saved = self.session.perform(command);
		match (preview, &saved) {
			(Ok(preview), Ok(_)) => {
				// Rows and envelopes the command makes have new ids each time it's planned.
				let named = |effects: &CardEffects| {
					let mut effects = effects.clone();
					for (index, moved) in effects.set_asides.iter_mut().enumerate() {
						if !before.transactions.contains_key(&moved.transaction) {
							moved.transaction = TransactionId::new(format!("made-{index}"));
						}
						for place in [&mut moved.from, &mut moved.to] {
							if let Envelope::Category(id) = place
								&& !before.categories.contains_key(id)
							{
								*id = cat("made");
							}
						}
					}
					effects
				};
				assert_eq!(named(&preview.effects), named(self.session.card_effects()));
				let made = |id: &CategoryId| {
					if before.categories.contains_key(id) {
						id.clone()
					} else {
						cat("made")
					}
				};
				let on = |account: &AccountId| {
					let known = before.accounts.contains_key(account);
					known.then(|| account.clone())
				};
				let mut said: Vec<_> = preview
					.written
					.iter()
					.map(|row| {
						let envelopes: BTreeSet<_> = row
							.envelopes
							.iter()
							.map(|id| id.as_ref().map(made))
							.collect();
						(on(&row.account), row.amount, envelopes)
					})
					.collect();
				let new: Vec<_> = self
					.data()
					.transactions
					.values()
					.filter(|row| !row.tombstone && !before.transactions.contains_key(&row.id))
					.filter(|row| !self.data().value_updates.contains_key(&row.id))
					.collect();
				let mut saved: Vec<_> = new
					.iter()
					.filter(|row| !matches!(row.split, SplitRole::Child { .. }))
					.map(|row| {
						let envelopes: BTreeSet<_> = new
							.iter()
							.filter(|line| match &line.split {
								SplitRole::Child { parent } => *parent == row.id,
								SplitRole::Parent => false,
								SplitRole::None => line.id == row.id,
							})
							.map(|line| line.category.as_ref().map(made))
							.collect();
						(on(&row.account), row.amount, envelopes)
					})
					.collect();
				said.sort();
				saved.sort();
				assert_eq!(said, saved, "the rows a save adds");
				let sheet = self.sheet();
				let after = sheet.month(preview.month).unwrap().summary.to_budget;
				assert_eq!(preview.to_budget, after, "To Budget in {}", preview.month);
				let short = sheet_before.and_then(|before| {
					let last = preview.month.max(self.session.today().year_month());
					before
						.months()
						.iter()
						.copied()
						.filter(|month| (preview.month..=last).contains(month))
						.filter_map(|month| {
							let left = sheet.summary(month)?.to_budget;
							let had = before.summary(month)?.to_budget;
							(left < Money::ZERO && left < had).then_some((left, month))
						})
						.min()
				});
				let said = preview.to_budget_short;
				assert_eq!(said.map(|short| (short.to_budget, short.month)), short);
			}
			(Err(preview), Err(saved)) => assert_eq!(preview.to_string(), saved.to_string()),
			(preview, saved) => panic!("the preview said {preview:?} and the save {saved:?}"),
		}
		saved.map(|_| ())
	}

	/// An ordinary account with a known id.
	pub fn account(&mut self, id: &str, kind: NewAccountKind) {
		let id = id.to_owned();
		self.write(move |data| {
			let new = NewAccount {
				name: id.clone(),
				kind,
				starting_balance: Money::ZERO,
				loan: None,
			};
			let rows =
				veritas_session::accounts::create_account(data, &new, day("2027-01-01"), 0.0)?
					.0
					.into_iter()
					.map(|row| match row {
						Row::Account(account) => Row::Account(Account {
							id: AccountId::new(id.as_str()),
							..account
						}),
						Row::Payee(payee) => Row::Payee(Payee {
							id: PayeeId::new(format!("to-{id}")),
							transfer_account: Some(AccountId::new(id.as_str())),
							..payee
						}),
						Row::PayeeMapping(_) => Row::PayeeMapping(PayeeMapping {
							from: PayeeId::new(format!("to-{id}")),
							to: PayeeId::new(format!("to-{id}")),
						}),
						Row::AccountMeta(mut row) => {
							row.account = AccountId::new(id.as_str());
							Row::AccountMeta(row)
						}
						other => other,
					})
					.collect();
			Ok(rows)
		});
	}

	/// `name` is an account id, or a card whose account is meant.
	pub fn acct(&self, name: &str) -> AccountId {
		self.data()
			.cards
			.get(&card(name))
			.and_then(|card| card.account.clone())
			.unwrap_or_else(|| AccountId::new(name))
	}

	pub fn to(&self, name: &str) -> PayeeId {
		transactions::transfer_payee(self.data(), &self.acct(name)).unwrap()
	}

	/// A card with an opening balance, dated `date`.
	pub fn stored(&mut self, kind: CardKind, id: &str, amount: i64, date: &str, envelope: &str) {
		let envelope = match envelope {
			"" => CardEnvelope::None,
			id => CardEnvelope::Existing(cat(id)),
		};
		self.loaded(
			kind,
			id,
			Load::already_had(cents(amount), day(date)),
			envelope,
			true,
		);
	}

	pub fn gift(&mut self, id: &str, amount: i64, date: &str) {
		self.stored(CardKind::Gift, id, amount, date, GIFT);
	}

	pub fn loaded(
		&mut self,
		kind: CardKind,
		id: &str,
		load: Load,
		envelope: CardEnvelope,
		follows_purchases: bool,
	) {
		self.run(WalletCommand::AddCard(NewCard {
			id: card(id),
			name: format!("{id} card"),
			look: look(),
			expiry: None,
			body: NewCardBody::StoredValue {
				kind,
				load: Some(load),
				envelope,
				follows_purchases,
			},
		}));
	}

	pub fn load(&self, amount: i64, date: &str, source: LoadSource) -> Load {
		Load {
			amount: cents(amount),
			date: day(date),
			source,
			payee: None,
			notes: None,
		}
	}

	pub fn save(&mut self, draft: Draft) {
		self.write(move |data| {
			Ok(transactions::add(data, &draft, &RuleBook::new(data), 1_000.0)?.rows)
		});
	}

	/// A row typed into an account's register.
	pub fn enter(
		&mut self,
		account: &str,
		id: &str,
		date: &str,
		amount: i64,
		category: Option<&str>,
	) {
		let mut row = draft(&self.acct(account), date, amount, category);
		row.id = Some(txn(id));
		self.save(row);
	}

	pub fn split(&mut self, account: &str, id: &str, date: &str, lines: Vec<Line>) {
		let total: i64 = lines.iter().map(|line| line.amount.minor()).sum();
		let mut row = draft(&self.acct(account), date, total, None);
		row.id = Some(txn(id));
		row.splits = lines;
		self.save(row);
	}

	/// A transfer typed on `from`'s side.
	pub fn move_money(&mut self, id: &str, from: &str, to: &str, date: &str, amount: i64) {
		let mut row = draft(&self.acct(from), date, -amount, None);
		row.id = Some(txn(id));
		row.payee = Some(self.to(to));
		self.save(row);
	}

	pub fn edit(&mut self, id: &str, change: impl Fn(&mut Draft)) {
		let id = txn(id);
		self.write(move |data| {
			let mut draft = transactions::draft_of(data, &id)?;
			change(&mut draft);
			transactions::edit(data, &id, &draft, Some(&RuleBook::new(data)), 2_000.0)
		});
	}

	pub fn delete(&mut self, id: &str) {
		let id = txn(id);
		self.write(move |data| transactions::delete(data, &id));
	}

	pub fn put_away(&mut self, id: &str) {
		self.run(WalletCommand::PutAway { card: card(id) });
	}

	/// The balance update to `says` from the balance as it is.
	pub fn says(&mut self, id: &str, row: &str, says: i64) {
		let seen = cents(self.balance(id));
		self.run(WalletCommand::UpdateBalance {
			card: card(id),
			row: txn(row),
			says: cents(says),
			seen,
			category: None,
		});
	}

	pub fn budget(&mut self, month: &str, category: &str, amount: i64) {
		self.budget_all(month, &[(category, amount)]);
	}

	fn budget_all(&mut self, month: &str, cells: &[(&str, i64)]) {
		let today = self.session.today();
		let rows = self
			.session
			.with_sheet(today, |data, sheet| {
				let mut rows = Vec::new();
				for (id, amount) in cells {
					let writes = veritas_engine::BudgetEditor::new(data, sheet).set_budget(
						ym(month),
						&cat(id),
						cents(*amount),
					)?;
					rows.extend(veritas_session::writes::rows(data, &writes));
				}
				Ok(rows)
			})
			.unwrap();
		self.write(move |_| Ok(rows.clone()));
	}

	/// Moves budget by hand, in `month`, as one step.
	pub fn move_budget(&mut self, month: &str, amount: i64, from: &str, to: &str) {
		if from != to {
			let from = (from, self.budgeted(month, from) - amount);
			let to = (to, self.budgeted(month, to) + amount);
			self.budget_all(month, &[from, to]);
		}
	}

	pub fn balance(&self, account: &str) -> i64 {
		let id = self.acct(account);
		veritas_session::accounts::balances(self.data(), &id)
			.unwrap()
			.total
			.minor()
	}

	pub fn budgeted(&self, month: &str, category: &str) -> i64 {
		self.data()
			.budget_cells
			.get(&(ym(month), cat(category)))
			.map_or(0, |cell| cell.budgeted.minor())
	}

	pub fn available(&self, month: &str, category: &str) -> i64 {
		self.sheet()
			.category(ym(month), &cat(category))
			.unwrap()
			.balance
			.minor()
	}

	pub fn to_budget(&self, month: &str) -> i64 {
		self.sheet()
			.month(ym(month))
			.unwrap()
			.summary
			.to_budget
			.minor()
	}

	/// Worked out from the rows, so a stale cached sheet can't agree with it.
	pub fn sheet(&self) -> veritas_engine::EnvelopeSheet {
		veritas_engine::EnvelopeSheet::compute(self.data(), self.session.today()).unwrap()
	}

	pub fn net_worth(&self, on: &str) -> i64 {
		net_worth(&classify(self.data()), day(on)).unwrap().minor()
	}

	/// Income, expenses and net profit in a month, with the equity identity
	/// checked on the way.
	pub fn month(&self, month: &str) -> (i64, i64, i64) {
		let data = self.data();
		let classification = classify(data);
		let period = Period::month(ym(month));
		let equity = owners_equity(data, &classification, period).unwrap();
		assert_eq!(equity.unexplained().unwrap(), Money::ZERO, "{month} equity");
		let report = net_profit(data, &classification, period).unwrap();
		(
			report.income.total.minor(),
			report.expenses.total.minor(),
			report.net_profit.total.minor(),
		)
	}

	pub fn row(&self, id: &str) -> &Transaction {
		&self.data().transactions[&txn(id)]
	}

	/// What a row's record says moved into the card's envelope, `None` with no
	/// record.
	pub fn recorded(&self, id: &str) -> Option<i64> {
		self.data()
			.card_moves
			.get(&txn(id))
			.map(|record| record.amount.minor())
	}

	/// The amounts the last command moved, as `from > to amount`.
	pub fn moved(&self) -> Vec<String> {
		let place = |place: &veritas_engine::Envelope| match place {
			veritas_engine::Envelope::ToBudget => "to-budget".to_owned(),
			veritas_engine::Envelope::Category(id) => id.to_string(),
		};
		self.session
			.card_effects()
			.set_asides
			.iter()
			.map(|step| {
				format!(
					"{} > {} {}",
					place(&step.from),
					place(&step.to),
					step.amount.minor()
				)
			})
			.collect()
	}

	pub fn page(&self) -> WalletPage {
		wallet_page(self.data(), &classify(self.data()), self.session.today()).unwrap()
	}

	pub fn face(&self, id: &str) -> CardView {
		self.page()
			.cards
			.into_iter()
			.find(|view| view.id == card(id))
			.unwrap()
	}

	/// Undoes the last step, checks everything is as it was in `before`, and
	/// puts it back.
	pub fn check_undo(&mut self, before: &BudgetData) {
		let after = self.data().clone();
		self.session.undo().unwrap();
		same(self.data(), before, "undo");
		self.session.redo().unwrap();
		same(self.data(), &after, "redo");
	}
}
