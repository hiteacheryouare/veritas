//! The register as one paged screen model (R-ACC-2, R-PERF-3): rows read the
//! way `v_transactions` shows them, with payees and categories through their
//! mappings, split lines under their parent and the other side of a transfer.

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, PayeeId, ScheduleId, SplitRole,
	TagId, Transaction, TransactionId, is_js_whitespace,
};

use crate::transactions::{alive, children, register_order, transfer_account};

/// Which rows a register lists (ST-12.1). On budget and Off budget are open
/// accounts only, as Actual's are; All also lists closed accounts' rows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Scope {
	Account(AccountId),
	OnBudget,
	OffBudget,
	All,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
	Uncleared,
	Cleared,
	Reconciled,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Filter {
	/// Case-insensitive text in the payee, category, account or notes.
	pub search: Option<String>,
	pub status: Option<Status>,
	pub from: Option<CivilDate>,
	pub to: Option<CivilDate>,
	pub category: Option<CategoryId>,
	pub payee: Option<PayeeId>,
	/// On-budget rows with no category that need one (dc/queries/index.ts:45-55).
	pub uncategorized: bool,
	/// Rows whose notes, or a line's notes, carry exactly this tag.
	pub tag: Option<String>,
}

impl Filter {
	/// A search of only spaces matches everything, so it is no filter.
	fn is_empty(&self) -> bool {
		let mut filter = self.clone();
		filter.search = filter.search.filter(|s| !s.trim().is_empty());
		filter == Filter::default()
	}

	/// Nothing but a date range, which keeps the running balance.
	fn dates_only(&self) -> bool {
		Filter {
			from: None,
			to: None,
			..self.clone()
		}
		.is_empty()
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SortKey {
	/// Actual's own order: newest first.
	Date,
	Account,
	Payee,
	Category,
	Notes,
	Amount,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sort {
	pub key: SortKey,
	pub ascending: bool,
}

impl Sort {
	pub const DEFAULT: Sort = Sort {
		key: SortKey::Date,
		ascending: false,
	};
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Line {
	pub id: TransactionId,
	pub amount: Money,
	pub payee: Option<PayeeId>,
	pub payee_name: Option<String>,
	pub category: Option<CategoryId>,
	pub category_name: Option<String>,
	pub notes: Option<String>,
	pub transfer_account: Option<AccountId>,
	pub counterpart: Option<TransactionId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RegisterRow {
	pub id: TransactionId,
	pub account: AccountId,
	pub account_name: String,
	pub date: CivilDate,
	pub amount: Money,
	pub payee: Option<PayeeId>,
	/// A transfer payee reads as its account's name.
	pub payee_name: Option<String>,
	pub category: Option<CategoryId>,
	pub category_name: Option<String>,
	pub notes: Option<String>,
	pub tags: Vec<String>,
	pub cleared: bool,
	pub reconciled: bool,
	/// The account on the other side of a transfer, and its row.
	pub transfer_account: Option<AccountId>,
	pub counterpart: Option<TransactionId>,
	/// When the other side is a split line, its split: deleting this row
	/// deletes that whole split, so the shell confirms first (DEBT-6 A.5).
	pub counterpart_parent: Option<TransactionId>,
	pub lines: Vec<Line>,
	/// A split whose lines don't add up to it, as some imported files hold:
	/// `amount − sum(lines)`. Shown, never fixed silently (edge case 6).
	pub split_difference: Option<Money>,
	pub starting_balance: bool,
	pub schedule: Option<ScheduleId>,
	/// An About or Between bill's posted row that still holds the estimate
	/// Actual's schedule service posts: not cleared, not reconciled, and its
	/// amount unchanged. Derived, never stored, so rows Actual posted count.
	/// Interest we added is one too, on the same terms (INT-3.3).
	pub is_unconfirmed_estimate: bool,
	/// VAL-3.9: a row derived from a stated value, shown as "Value update"
	/// and never edited as a row. The value it comes from.
	pub value_update: Option<veritas_domain::ValuationId>,
	pub needs_actual: Option<String>,
	/// The account's balance after this row, in a single account's register
	/// in Actual's order with no filter but a date range.
	pub running_balance: Option<Money>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Page {
	/// Rows matching the scope and filter, across all pages.
	pub total: usize,
	pub rows: Vec<RegisterRow>,
}

fn in_scope(data: &BudgetData, scope: &Scope, row: &Transaction) -> bool {
	let account = data.accounts.get(&row.account);
	match scope {
		Scope::Account(id) => &row.account == id,
		Scope::OnBudget => account.is_some_and(|a| !a.off_budget && !a.closed && !a.tombstone),
		Scope::OffBudget => account.is_some_and(|a| a.off_budget && !a.closed && !a.tombstone),
		Scope::All => account.is_some_and(|a| !a.tombstone),
	}
}

fn payee_name(data: &BudgetData, payee: Option<&PayeeId>) -> (Option<PayeeId>, Option<String>) {
	let Some(payee) = payee else {
		return (None, None);
	};
	let mapped = data.resolve_payee(payee).unwrap_or(payee);
	let Some(found) = data.payees.get(mapped).filter(|p| !p.tombstone) else {
		return (None, None);
	};
	let name = match &found.transfer_account {
		Some(account) => data.accounts.get(account).map(|a| a.name.clone()),
		None => Some(found.name.clone()),
	};
	(Some(mapped.clone()), name)
}

fn category_name(
	data: &BudgetData,
	category: Option<&CategoryId>,
) -> (Option<CategoryId>, Option<String>) {
	let resolved = category
		.and_then(|category| data.resolve_category(category))
		.and_then(|category| data.categories.get(category))
		.filter(|category| !category.tombstone);
	match resolved {
		Some(category) => (Some(category.id.clone()), Some(category.name.clone())),
		None => (None, None),
	}
}

/// Actual's `extractTagsFromText` (shared/tags.ts:34-48): each `#word` in
/// the notes once, in order. A tag ends at JavaScript's whitespace or
/// another `#`, and a doubled `#` escapes it.
pub fn tags(notes: Option<&str>) -> Vec<String> {
	let mut found: Vec<String> = Vec::new();
	let text = notes.unwrap_or_default();
	let mut previous = None;
	let mut chars = text.char_indices().peekable();
	while let Some((at, c)) = chars.next() {
		if c == '#' && previous != Some('#') {
			let start = at + 1;
			let mut end = start;
			while let Some(&(next_at, next)) = chars.peek() {
				if next == '#' || is_js_whitespace(next) {
					break;
				}
				end = next_at + next.len_utf8();
				chars.next();
			}
			if end > start {
				let tag = &text[start..end];
				if !found.iter().any(|seen| seen == tag) {
					found.push(tag.to_owned());
				}
				previous = text[..end].chars().next_back();
				continue;
			}
		}
		previous = Some(c);
	}
	found
}

fn line(data: &BudgetData, row: &Transaction) -> Line {
	let (payee, payee_name) = payee_name(data, row.payee.as_ref());
	let (category, category_name) = category_name(data, row.category.as_ref());
	Line {
		id: row.id.clone(),
		amount: row.amount,
		payee,
		payee_name,
		category,
		category_name,
		notes: row.notes.clone(),
		transfer_account: row
			.transfer
			.as_ref()
			.and(transfer_account(data, row.payee.as_ref())),
		counterpart: row.transfer.clone(),
	}
}

fn unconfirmed_estimate(data: &BudgetData, row: &Transaction) -> bool {
	let bill = || {
		row.schedule
			.as_ref()
			.and_then(|id| data.schedules.get(id))
			.and_then(|schedule| veritas_rules::estimated_amount(schedule, data))
			== Some(row.amount)
	};
	!row.cleared && !row.reconciled && (bill() || data.is_estimated_interest(row))
}

fn row_model(
	data: &BudgetData,
	row: &Transaction,
	children: &[&Transaction],
) -> Result<RegisterRow, CoreError> {
	let lines: Vec<Line> = if row.split == SplitRole::Parent {
		children.iter().map(|child| line(data, child)).collect()
	} else {
		Vec::new()
	};
	let split_difference = if row.split == SplitRole::Parent {
		let total = Money::checked_sum(lines.iter().map(|l| l.amount))?;
		let difference = row.amount.checked_sub(total)?;
		(difference != Money::ZERO).then_some(difference)
	} else {
		None
	};
	let head = line(data, row);
	let (category, category_name) = if row.split == SplitRole::Parent {
		(None, None)
	} else {
		(head.category, head.category_name)
	};
	Ok(RegisterRow {
		id: row.id.clone(),
		account: row.account.clone(),
		account_name: data
			.accounts
			.get(&row.account)
			.map(|a| a.name.clone())
			.unwrap_or_default(),
		date: row.date,
		amount: row.amount,
		payee: head.payee,
		payee_name: head.payee_name,
		category,
		category_name,
		notes: row.notes.clone(),
		tags: tags(row.notes.as_deref()),
		cleared: row.cleared,
		reconciled: row.reconciled,
		transfer_account: head.transfer_account,
		counterpart: head.counterpart,
		counterpart_parent: crate::transactions::counterpart_parent(data, row),
		lines,
		split_difference,
		starting_balance: row.starting_balance,
		schedule: row.schedule.clone(),
		is_unconfirmed_estimate: unconfirmed_estimate(data, row),
		value_update: data.value_updates.get(&row.id).cloned(),
		needs_actual: data
			.transaction_meta
			.get(&row.id)
			.and_then(|meta| meta.needs_actual.clone()),
		running_balance: None,
	})
}

fn matches(data: &BudgetData, filter: &Filter, row: &Transaction, lines: &[&Transaction]) -> bool {
	if filter.from.is_some_and(|from| row.date < from) || filter.to.is_some_and(|to| row.date > to)
	{
		return false;
	}
	if let Some(status) = filter.status {
		let actual = if row.reconciled {
			Status::Reconciled
		} else if row.cleared {
			Status::Cleared
		} else {
			Status::Uncleared
		};
		if actual != status {
			return false;
		}
	}
	let rows_and_lines = || std::iter::once(row).chain(lines.iter().copied());
	if let Some(category) = &filter.category {
		let hit = rows_and_lines().any(|r| {
			r.split != SplitRole::Parent
				&& category_name(data, r.category.as_ref()).0.as_ref() == Some(category)
		});
		if !hit {
			return false;
		}
	}
	if let Some(tag) = &filter.tag
		&& !rows_and_lines().any(|r| tags(r.notes.as_deref()).iter().any(|t| t == tag))
	{
		return false;
	}
	if let Some(payee) = &filter.payee
		&& !rows_and_lines().any(|r| payee_name(data, r.payee.as_ref()).0.as_ref() == Some(payee))
	{
		return false;
	}
	if filter.uncategorized {
		let on_budget = data
			.accounts
			.get(&row.account)
			.is_some_and(|a| !a.off_budget);
		let needs = rows_and_lines().any(|r| {
			r.split != SplitRole::Parent
				&& category_name(data, r.category.as_ref()).0.is_none()
				&& transfer_account(data, r.payee.as_ref())
					.and_then(|to| data.accounts.get(&to))
					.is_none_or(|to| to.off_budget)
		});
		if !on_budget || !needs {
			return false;
		}
	}
	if let Some(search) = filter
		.search
		.as_deref()
		.map(str::trim)
		.filter(|s| !s.is_empty())
	{
		let search = search.to_lowercase();
		let has = |text: Option<String>| text.is_some_and(|t| t.to_lowercase().contains(&search));
		let account = data.accounts.get(&row.account).map(|a| a.name.clone());
		let hit = has(account)
			|| rows_and_lines().any(|r| {
				has(payee_name(data, r.payee.as_ref()).1)
					|| has(category_name(data, r.category.as_ref()).1)
					|| has(r.notes.clone())
			});
		if !hit {
			return false;
		}
	}
	true
}

/// The register's rows in order, with running balances when they apply: the
/// part of a page that reads every row. The session keeps one between
/// commits so scrolling only builds the rows it shows (R-PERF-3).
#[derive(Clone, Debug, PartialEq)]
pub struct Index {
	pub scope: Scope,
	pub filter: Filter,
	pub sort: Sort,
	ids: Vec<TransactionId>,
	balances: Vec<Money>,
	lines: std::collections::HashMap<TransactionId, Vec<TransactionId>>,
}

impl Index {
	pub fn answers(&self, scope: &Scope, filter: &Filter, sort: Sort) -> bool {
		self.scope == *scope && self.filter == *filter && self.sort == sort
	}

	pub fn page(&self, data: &BudgetData, offset: usize, limit: usize) -> Result<Page, CoreError> {
		let mut rows = Vec::new();
		for (index, id) in self.ids.iter().enumerate().skip(offset).take(limit) {
			let Some(found) = data.transactions.get(id) else {
				continue;
			};
			let lines: Vec<&Transaction> = self
				.lines
				.get(id)
				.into_iter()
				.flatten()
				.filter_map(|line| data.transactions.get(line))
				.collect();
			let mut model = row_model(data, found, &lines)?;
			model.running_balance = self.balances.get(index).copied();
			rows.push(model);
		}
		Ok(Page {
			total: self.ids.len(),
			rows,
		})
	}
}

/// One page of the register: `offset` rows in, at most `limit` long.
pub fn page(
	data: &BudgetData,
	scope: &Scope,
	filter: &Filter,
	sort: Sort,
	offset: usize,
	limit: usize,
) -> Result<Page, CoreError> {
	index(data, scope, filter, sort)?.page(data, offset, limit)
}

pub fn index(
	data: &BudgetData,
	scope: &Scope,
	filter: &Filter,
	sort: Sort,
) -> Result<Index, CoreError> {
	let mut lines_of: std::collections::HashMap<&TransactionId, Vec<&Transaction>> =
		std::collections::HashMap::new();
	if !filter.is_empty() {
		for row in data.transactions.values().filter(|r| !r.tombstone) {
			if let SplitRole::Child { parent } = &row.split {
				lines_of.entry(parent).or_default().push(row);
			}
		}
	}
	let mut rows: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| !matches!(row.split, SplitRole::Child { .. }))
		.filter(|row| alive(data, row) && in_scope(data, scope, row))
		.filter(|row| {
			filter.is_empty()
				|| matches(
					data,
					filter,
					row,
					lines_of.get(&row.id).map_or(&[][..], Vec::as_slice),
				)
		})
		.collect();
	rows.sort_by(|a, b| register_order(a, b));
	let sort_text = |row: &&Transaction| -> String {
		match sort.key {
			SortKey::Account => data
				.accounts
				.get(&row.account)
				.map(|a| a.name.to_lowercase()),
			SortKey::Payee => payee_name(data, row.payee.as_ref())
				.1
				.map(|n| n.to_lowercase()),
			SortKey::Category => category_name(data, row.category.as_ref())
				.1
				.map(|n| n.to_lowercase()),
			SortKey::Notes => row.notes.as_ref().map(|n| n.to_lowercase()),
			SortKey::Date | SortKey::Amount => None,
		}
		.unwrap_or_default()
	};
	match sort.key {
		SortKey::Date if !sort.ascending => {}
		SortKey::Date => rows.reverse(),
		SortKey::Amount => rows.sort_by(|a, b| {
			let order = a.amount.cmp(&b.amount);
			if sort.ascending {
				order
			} else {
				order.reverse()
			}
		}),
		_ => {
			rows.sort_by_cached_key(sort_text);
			if !sort.ascending {
				rows.reverse();
			}
		}
	}
	// Actual 26.12 shows the running balance in either date order, oldest
	// first included (`Account.tsx` `canCalculateBalance`, `calculateBalances`).
	let running =
		matches!(scope, Scope::Account(_)) && filter.dates_only() && sort.key == SortKey::Date;
	let mut balances = Vec::new();
	if running && filter.is_empty() {
		let mut balance = Money::ZERO;
		let oldest_first: Box<dyn Iterator<Item = &&Transaction>> = if sort.ascending {
			Box::new(rows.iter())
		} else {
			Box::new(rows.iter().rev())
		};
		for row in oldest_first {
			balance = balance.checked_add(row.amount)?;
			balances.push(balance);
		}
		if !sort.ascending {
			balances.reverse();
		}
	} else if running {
		let after = running_balances(data, scope)?;
		balances = rows
			.iter()
			.map(|row| after.get(&row.id).copied().unwrap_or(Money::ZERO))
			.collect();
	}
	Ok(Index {
		scope: scope.clone(),
		filter: filter.clone(),
		sort,
		lines: line_index(data, &rows),
		ids: rows.into_iter().map(|row| row.id.clone()).collect(),
		balances,
	})
}

/// The balance after every row of a one-account register, over all its rows,
/// so a date range still shows the account's real balance.
fn running_balances(
	data: &BudgetData,
	scope: &Scope,
) -> Result<std::collections::HashMap<TransactionId, Money>, CoreError> {
	let mut rows: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| !matches!(row.split, SplitRole::Child { .. }))
		.filter(|row| alive(data, row) && in_scope(data, scope, row))
		.collect();
	rows.sort_by(|a, b| register_order(a, b));
	let mut balance = Money::ZERO;
	let mut after = std::collections::HashMap::with_capacity(rows.len());
	for row in rows.iter().rev() {
		balance = balance.checked_add(row.amount)?;
		after.insert(row.id.clone(), balance);
	}
	Ok(after)
}

/// Each listed split's live lines in Actual's order, from one pass.
fn line_index(
	data: &BudgetData,
	rows: &[&Transaction],
) -> std::collections::HashMap<TransactionId, Vec<TransactionId>> {
	let parents: std::collections::HashSet<&TransactionId> = rows
		.iter()
		.filter(|row| row.split == SplitRole::Parent)
		.map(|row| &row.id)
		.collect();
	let mut lines: std::collections::HashMap<TransactionId, Vec<&Transaction>> = Default::default();
	if !parents.is_empty() {
		for row in data.transactions.values().filter(|row| !row.tombstone) {
			if let SplitRole::Child { parent } = &row.split
				&& parents.contains(parent)
			{
				lines.entry(parent.clone()).or_default().push(row);
			}
		}
	}
	lines
		.into_iter()
		.map(|(parent, mut children)| {
			children.sort_by(|a, b| {
				b.sort_order
					.total_cmp(&a.sort_order)
					.then_with(|| a.id.cmp(&b.id))
			});
			(parent, children.into_iter().map(|c| c.id.clone()).collect())
		})
		.collect()
}

/// The header's figures (ST-12): sums over the scope's rows, split parents
/// left out, and over the rows matching the filter when there is one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Totals {
	pub balance: Money,
	pub cleared: Money,
	pub uncleared: Money,
	/// Set only while a filter is active (ST-12.6).
	pub filtered: Option<Money>,
}

pub fn totals(data: &BudgetData, scope: &Scope, filter: &Filter) -> Result<Totals, CoreError> {
	let mut totals = Totals {
		balance: Money::ZERO,
		cleared: Money::ZERO,
		uncleared: Money::ZERO,
		filtered: (!filter.is_empty()).then_some(Money::ZERO),
	};
	for row in data.transactions.values() {
		if row.split == SplitRole::Parent || !alive(data, row) || !in_scope(data, scope, row) {
			continue;
		}
		totals.balance = totals.balance.checked_add(row.amount)?;
		if row.cleared {
			totals.cleared = totals.cleared.checked_add(row.amount)?;
		} else {
			totals.uncleared = totals.uncleared.checked_add(row.amount)?;
		}
		if let Some(filtered) = totals.filtered
			&& matches(data, filter, row, &[])
		{
			totals.filtered = Some(filtered.checked_add(row.amount)?);
		}
	}
	Ok(totals)
}

/// One row, as the register shows it, for refreshing after an edit.
pub fn row(data: &BudgetData, id: &TransactionId) -> Result<RegisterRow, CoreError> {
	let found = data
		.transactions
		.get(id)
		.filter(|row| alive(data, row))
		.ok_or_else(|| CoreError::NotFound {
			entity: "transaction",
			id: id.to_string(),
		})?;
	row_model(data, found, &children(data, id))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BalancePoint {
	pub date: CivilDate,
	pub balance: Money,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BalanceHistory {
	/// End-of-day balances, oldest first: the range's first and last day and
	/// each day in between with activity.
	pub points: Vec<BalancePoint>,
	/// `None` when the first balance is 0.
	pub change: Option<BalanceChange>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BalanceChange {
	/// `(last - first) / |first|` in tenths of a percent (ST-9.7).
	pub tenths: i64,
	/// What a loan shows instead. `None` unless it owed at the start, and owes
	/// or is paid off at the end (ST-9.10).
	pub debt: Option<DebtChange>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DebtChange {
	/// The size of the change, in tenths of a percent.
	pub tenths: i64,
	pub way: DebtWay,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DebtWay {
	Less,
	More,
	/// Too small to show.
	Same,
}

fn balance_change(first: Money, last: Money) -> Option<BalanceChange> {
	let base = i128::from(first.minor()).abs();
	let moved = (i128::from(last.minor()) - i128::from(first.minor())) * 1000;
	let size = (2 * moved.abs() + base).checked_div(2 * base)?;
	let tenths = i64::try_from(moved.signum() * size).ok()?;
	let debt = (first.is_negative() && last <= Money::ZERO).then(|| {
		// Rounding never says a debt is paid off while some of it is still owed.
		let most = if last.is_negative() && tenths > 0 {
			999
		} else {
			i64::MAX
		};
		DebtChange {
			tenths: tenths.saturating_abs().min(most),
			way: match tenths.signum() {
				1 => DebtWay::Less,
				-1 => DebtWay::More,
				_ => DebtWay::Same,
			},
		}
	});
	Some(BalanceChange { tenths, debt })
}

/// The earliest date, `today` or before, among the rows `totals` sums
/// (ST-9.7), where the graph of the scope's whole history starts.
pub fn first_date(data: &BudgetData, scope: &Scope, today: CivilDate) -> Option<CivilDate> {
	data.transactions
		.values()
		.filter(|row| row.split != SplitRole::Parent && row.date <= today)
		.filter(|row| in_scope(data, scope, row) && alive(data, row))
		.map(|row| row.date)
		.min()
}

/// An account's balance over `from..=to`, over live rows with split parents
/// left out, as the balances in `accounts()` count them.
pub fn balance_history(
	data: &BudgetData,
	account: &AccountId,
	from: CivilDate,
	to: CivilDate,
) -> Result<BalanceHistory, CoreError> {
	crate::accounts::live_account(data, account)?;
	scope_balance_history(data, &Scope::Account(account.clone()), from, to)
}

/// The summed end-of-day balance of every account in `scope`, from the same
/// rows `totals` sums, so the last day's point is the register's balance.
pub fn scope_balance_history(
	data: &BudgetData,
	scope: &Scope,
	from: CivilDate,
	to: CivilDate,
) -> Result<BalanceHistory, CoreError> {
	if from > to {
		return Err(CoreError::Invalid(
			"The range ends before it starts.".to_owned(),
		));
	}
	let mut before = Money::ZERO;
	let mut by_day: std::collections::BTreeMap<CivilDate, Money> = Default::default();
	for row in data.transactions.values() {
		if !in_scope(data, scope, row) || row.split == SplitRole::Parent || !alive(data, row) {
			continue;
		}
		if row.date < from {
			before = before.checked_add(row.amount)?;
		} else if row.date <= to {
			let day = by_day.entry(row.date).or_insert(Money::ZERO);
			*day = day.checked_add(row.amount)?;
		}
	}
	by_day.entry(from).or_insert(Money::ZERO);
	by_day.entry(to).or_insert(Money::ZERO);
	let mut balance = before;
	let mut points = Vec::with_capacity(by_day.len());
	for (date, moved) in by_day {
		balance = balance.checked_add(moved)?;
		points.push(BalancePoint { date, balance });
	}
	let first = points.first().map_or(Money::ZERO, |p| p.balance);
	let last = points.last().map_or(Money::ZERO, |p| p.balance);
	let change = balance_change(first, last);
	Ok(BalanceHistory { points, change })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagSummary {
	/// Its row in the `tags` table. One only written in notes has none.
	pub id: Option<TagId>,
	pub name: String,
	pub color: Option<String>,
	pub hidden: bool,
	/// Live rows whose notes carry the tag.
	pub count: usize,
}

/// Every tag: those in Actual's `tags` table and those only written in
/// notes, most used first, then by name.
pub fn tag_summaries(data: &BudgetData) -> Vec<TagSummary> {
	let mut counts: std::collections::HashMap<String, usize> = Default::default();
	for row in data.transactions.values().filter(|row| alive(data, row)) {
		for tag in tags(row.notes.as_deref()) {
			*counts.entry(tag).or_default() += 1;
		}
	}
	let mut summaries: Vec<TagSummary> = data
		.tags
		.values()
		.filter(|tag| !tag.tombstone)
		.map(|tag| TagSummary {
			id: Some(tag.id.clone()),
			name: tag.name.clone(),
			color: tag.color.clone(),
			hidden: tag.hidden,
			count: counts.remove(&tag.name).unwrap_or(0),
		})
		.collect();
	summaries.extend(counts.into_iter().map(|(name, count)| TagSummary {
		id: None,
		name,
		color: None,
		hidden: false,
		count,
	}));
	summaries.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
	summaries
}

#[cfg(test)]
mod tests {
	use super::{BalanceChange, DebtChange, DebtWay, balance_change, tags};
	use veritas_domain::Money;

	fn change_of(first: i64, last: i64) -> Option<BalanceChange> {
		balance_change(Money::from_minor(first), Money::from_minor(last))
	}

	/// ST-9.7, with a half going away from zero.
	#[test]
	fn a_balance_change_is_exact_tenths_of_a_percent() {
		let tenths = |first, last| change_of(first, last).map(|change| change.tenths);
		assert_eq!(tenths(-100_000, -50_000), Some(500));
		assert_eq!(tenths(-100_000, -150_000), Some(-500));
		assert_eq!(tenths(200_000, 200_100), Some(1));
		assert_eq!(tenths(200_000, 199_900), Some(-1));
		assert_eq!(tenths(0, 100), None);
		assert_eq!(tenths(1, i64::MAX), None, "too big to show");
	}

	/// ST-9.10.
	#[test]
	fn a_loans_change_says_which_way_the_debt_went() {
		let debt = |first, last| change_of(first, last).and_then(|change| change.debt);
		let went = |tenths, way| Some(DebtChange { tenths, way });
		assert_eq!(debt(-3_000_000, -2_500_000), went(167, DebtWay::Less));
		assert_eq!(debt(-2_500_000, -3_000_000), went(200, DebtWay::More));
		assert_eq!(debt(-3_000_000, 0), went(1_000, DebtWay::Less));
		assert_eq!(debt(-3_000_000, -1_000), went(999, DebtWay::Less));
		assert_eq!(debt(-3_000_000, -1), went(999, DebtWay::Less));
		assert_eq!(debt(-1_000_000, -2_000_000), went(1_000, DebtWay::More));
		assert_eq!(debt(-3_000_000, -3_000_100), went(0, DebtWay::Same));
		assert_eq!(debt(-3_000_000, -3_000_000), went(0, DebtWay::Same));
		assert_eq!(debt(-100_000, 5_000), None);
		assert_eq!(debt(100_000, -5_000), None);
	}

	/// What Actual's `/(?<!#)#([^#\s]+)/g` finds in each note.
	#[test]
	fn tags_are_read_from_notes_as_actual_reads_them() {
		let read = |notes: &str| tags(Some(notes));
		assert_eq!(read("one #two ##three #four"), ["two", "four"]);
		assert_eq!(read("#one#two"), ["one", "two"]);
		assert_eq!(read("a#b #b"), ["b"]);
		assert_eq!(read("## # #"), Vec::<String>::new());
		assert_eq!(read("#café ok"), ["café"]);
		assert_eq!(read("#a\u{feff}b"), ["a"], "U+FEFF is JS whitespace");
		assert_eq!(read("#a\u{85}b"), ["a\u{85}b"], "U+0085 isn't");
		assert_eq!(read("#a\u{a0}#b\u{2028}c"), ["a", "b"]);
	}
}
