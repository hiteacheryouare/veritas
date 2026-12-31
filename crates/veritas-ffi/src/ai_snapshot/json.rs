use serde_json::{Map, Value, json};
use veritas_domain::{CoreError, Money};

use super::AiSnapshotAmounts;
use super::conventions;
use super::text::Shown;
use super::value::{
	Account, Bill, BudgetMonth, Counterpart, Envelope, EnvelopeGroup, FORMAT, Figures, Goal,
	Interest, Line, NetProfitMonth, Row, Snapshot, Totals, Transactions, VERSION,
};

fn put(map: &mut Map<String, Value>, key: &str, value: Option<impl Into<Value>>) {
	if let Some(value) = value {
		map.insert(key.to_owned(), value.into());
	}
}

struct Writer(Shown);

impl Writer {
	fn percent(&self) -> bool {
		self.0.percent()
	}

	/// An amount that percentages only drops with no share (SNAP-7.10).
	fn amount(&self, map: &mut Map<String, Value>, key: &str, money: Option<Money>) {
		if !self.percent() {
			put(map, key, money.map(|money| self.0.amount(money)));
		}
	}

	/// An amount, or its share of `base` under `{key}Share`. A share whose
	/// base is at or below 0 is absent (SNAP-7.9).
	fn figure(
		&self,
		map: &mut Map<String, Value>,
		key: &str,
		money: Money,
		base: Money,
	) -> Result<(), CoreError> {
		put(map, &self.0.key(key), self.0.of(money, base)?);
		Ok(())
	}
}

/// SNAP-7.10: a transaction or line shows which way money went, never how much.
fn direction(map: &mut Map<String, Value>, money: Money) {
	let way = if money.is_negative() {
		Some("out")
	} else if money.minor() > 0 {
		Some("in")
	} else {
		None
	};
	put(map, "direction", way);
}

fn pair(id: &str, name: &str) -> Value {
	json!({ "id": id, "name": name })
}

fn named(id: &Option<String>, name: &Option<String>) -> Option<Value> {
	match (id, name) {
		(Some(id), Some(name)) => Some(pair(id, name)),
		(Some(id), None) => Some(json!({ "id": id })),
		_ => None,
	}
}

/// SNAP-0.8.1: a left-out account is `{"leftOut": true}`. A bill keeps its
/// type, which C-21 needs to say whether the payment is spending.
fn counterpart(counterpart: &Counterpart, keep_type: bool) -> Value {
	let mut map = Map::new();
	if counterpart.left_out {
		map.insert("leftOut".to_owned(), json!(true));
		if keep_type {
			put(&mut map, "type", counterpart.kind);
		}
		return Value::Object(map);
	}
	map.insert("id".to_owned(), json!(counterpart.id));
	map.insert("name".to_owned(), json!(counterpart.name));
	put(&mut map, "type", counterpart.kind);
	Value::Object(map)
}

pub(super) fn render(snapshot: &Snapshot) -> Result<String, CoreError> {
	let w = Writer(Shown(snapshot.redaction.amounts));
	let assets = snapshot.totals.assets;
	let mut root = Map::new();
	root.insert("format".to_owned(), json!(FORMAT));
	root.insert("version".to_owned(), json!(VERSION));
	put(&mut root, "budgetId", snapshot.budget_id.clone());
	put(&mut root, "budgetName", snapshot.budget_name.clone());
	root.insert("asOf".to_owned(), json!(snapshot.as_of));
	root.insert("asOfDate".to_owned(), json!(snapshot.as_of_date));
	put(&mut root, "currency", snapshot.currency.clone());
	put(
		&mut root,
		"oldScaleNotice",
		snapshot.old_scale_notice.clone(),
	);
	root.insert("redaction".to_owned(), redaction(snapshot));
	root.insert(
		"conventions".to_owned(),
		json!(conventions::lines(snapshot)),
	);
	root.insert(
		"accounts".to_owned(),
		snapshot
			.accounts
			.iter()
			.map(|item| account(&w, item, &snapshot.totals))
			.collect::<Result<_, _>>()?,
	);
	let mut totals = Map::new();
	w.amount(&mut totals, "assets", Some(assets));
	w.figure(
		&mut totals,
		"liabilities",
		snapshot.totals.liabilities,
		assets,
	)?;
	w.figure(&mut totals, "netWorth", snapshot.totals.net_worth, assets)?;
	root.insert("totals".to_owned(), Value::Object(totals));
	root.insert(
		"months".to_owned(),
		snapshot
			.months
			.iter()
			.map(|item| month(&w, item))
			.collect::<Result<_, _>>()?,
	);
	root.insert(
		"goals".to_owned(),
		snapshot.goals.iter().map(|item| goal(&w, item)).collect(),
	);
	root.insert(
		"bills".to_owned(),
		json!({
			"missed": snapshot.missed_bills.iter().map(|item| bill(&w, item)).collect::<Vec<_>>(),
			"upcoming": snapshot.bills.iter().map(|item| bill(&w, item)).collect::<Vec<_>>(),
		}),
	);
	root.insert(
		"netProfit".to_owned(),
		snapshot
			.net_profit
			.iter()
			.map(|item| net_profit(&w, item))
			.collect::<Result<_, _>>()?,
	);
	root.insert(
		"transactions".to_owned(),
		match &snapshot.transactions {
			Some(list) => transactions(&w, list),
			None => json!({ "leftOut": true }),
		},
	);
	serde_json::to_string_pretty(&Value::Object(root))
		.map_err(|error| CoreError::Internal(format!("the snapshot didn't write as JSON: {error}")))
}

fn redaction(snapshot: &Snapshot) -> Value {
	let mut map = Map::new();
	map.insert(
		"hidePayees".to_owned(),
		json!(snapshot.redaction.hide_payees),
	);
	map.insert("hideNotes".to_owned(), json!(snapshot.redaction.hide_notes));
	match snapshot.redaction.amounts {
		AiSnapshotAmounts::Exact => {
			map.insert("rounding".to_owned(), json!("exact"));
		}
		AiSnapshotAmounts::RoundTo10 => {
			map.insert("rounding".to_owned(), json!("nearest"));
			map.insert("unit".to_owned(), json!(10));
		}
		AiSnapshotAmounts::RoundTo100 => {
			map.insert("rounding".to_owned(), json!("nearest"));
			map.insert("unit".to_owned(), json!(100));
		}
		AiSnapshotAmounts::Percent => {
			map.insert("rounding".to_owned(), json!("percent"));
		}
	}
	map.insert(
		"leftOut".to_owned(),
		json!({
			"accounts": snapshot.redaction.left_out_accounts,
			"categories": snapshot.redaction.left_out_categories,
			"transactions": snapshot.transactions.is_none(),
		}),
	);
	Value::Object(map)
}

/// SNAP-7.10: a balance is a share of assets when it is 0 or more, and of
/// liabilities when it is owed.
fn account(w: &Writer, account: &Account, totals: &Totals) -> Result<Value, CoreError> {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(account.id));
	map.insert("name".to_owned(), json!(account.name));
	map.insert("type".to_owned(), json!(account.kind));
	put(&mut map, "label", account.label);
	let base = if account.balance.is_negative() {
		totals.liabilities
	} else {
		totals.assets
	};
	w.figure(&mut map, "balance", account.balance, base)?;
	map.insert("closed".to_owned(), json!(account.closed));
	map.insert("deleted".to_owned(), json!(account.deleted));
	put(&mut map, "valueUpdatedOn", account.value_updated_on.clone());
	put(&mut map, "cardKind", account.card_kind);
	put(
		&mut map,
		"interest",
		account.interest.as_ref().map(|item| interest(w, item)),
	);
	Ok(Value::Object(map))
}

fn interest(w: &Writer, interest: &Interest) -> Value {
	let mut map = Map::new();
	if let Some((rate, basis)) = &interest.rate {
		map.insert("rate".to_owned(), json!(rate));
		map.insert("basis".to_owned(), json!(basis));
	}
	put(&mut map, "posting", interest.posting);
	put(&mut map, "paying", interest.paying);
	map.insert("estimatedOn".to_owned(), json!(interest.estimated_on));
	w.amount(&mut map, "unpaidEstimate", interest.unpaid);
	if !interest.waiting.is_empty() {
		let waiting = interest.waiting.iter().map(|(date, amount)| {
			let mut entry = Map::new();
			entry.insert("date".to_owned(), json!(date));
			w.amount(&mut entry, "amountEstimate", Some(*amount));
			Value::Object(entry)
		});
		map.insert("waitingEstimates".to_owned(), waiting.collect());
	}
	Value::Object(map)
}

fn figures(
	w: &Writer,
	map: &mut Map<String, Value>,
	figures: &Figures,
	base: Money,
) -> Result<(), CoreError> {
	match figures {
		Figures::Expense {
			budgeted,
			activity,
			available,
		} => {
			w.figure(map, "budgeted", *budgeted, base)?;
			w.figure(map, "activity", *activity, base)?;
			w.figure(map, "available", *available, base)
		}
		Figures::Income { received } => w.figure(map, "received", *received, base),
	}
}

fn month(w: &Writer, month: &BudgetMonth) -> Result<Value, CoreError> {
	let base = month.budget_income;
	let mut map = Map::new();
	map.insert("month".to_owned(), json!(month.month));
	w.figure(&mut map, "toBudget", month.to_budget, base)?;
	w.amount(&mut map, "budgetIncome", Some(base));
	w.figure(&mut map, "fromLastMonth", month.from_last_month, base)?;
	w.figure(
		&mut map,
		"overspentLastMonth",
		month.overspent_last_month,
		base,
	)?;
	w.figure(&mut map, "budgeted", month.budgeted, base)?;
	w.figure(&mut map, "forNextMonth", month.for_next_month, base)?;
	w.figure(&mut map, "activity", month.activity, base)?;
	w.figure(&mut map, "available", month.available, base)?;
	map.insert(
		"groups".to_owned(),
		month
			.groups
			.iter()
			.map(|item| group(w, item, base))
			.collect::<Result<_, _>>()?,
	);
	Ok(Value::Object(map))
}

fn group(w: &Writer, group: &EnvelopeGroup, base: Money) -> Result<Value, CoreError> {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(group.id));
	map.insert("name".to_owned(), json!(group.name));
	map.insert("hidden".to_owned(), json!(group.hidden));
	map.insert("isIncome".to_owned(), json!(group.is_income));
	figures(w, &mut map, &group.figures, base)?;
	map.insert(
		"envelopes".to_owned(),
		group
			.envelopes
			.iter()
			.map(|item| envelope(w, item, base))
			.collect::<Result<_, _>>()?,
	);
	Ok(Value::Object(map))
}

fn envelope(w: &Writer, envelope: &Envelope, base: Money) -> Result<Value, CoreError> {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(envelope.id));
	map.insert("name".to_owned(), json!(envelope.name));
	map.insert("hidden".to_owned(), json!(envelope.hidden));
	if envelope.archived {
		map.insert("archived".to_owned(), json!(true));
	}
	if envelope.closed_goal {
		map.insert("closedGoal".to_owned(), json!(true));
	}
	map.insert("kind".to_owned(), json!(envelope.kind));
	map.insert("rollover".to_owned(), json!(envelope.rollover));
	figures(w, &mut map, &envelope.figures, base)?;
	Ok(Value::Object(map))
}

fn goal(w: &Writer, goal: &Goal) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(goal.id));
	map.insert("categoryId".to_owned(), json!(goal.category_id));
	map.insert("name".to_owned(), json!(goal.name));
	map.insert("state".to_owned(), json!(goal.state));
	w.amount(&mut map, "target", Some(goal.target));
	put(&mut map, "reachedMonth", goal.reached_month.clone());
	put(&mut map, "closedMonth", goal.closed_month.clone());
	w.amount(&mut map, "available", goal.available);
	put(&mut map, "targetDate", goal.target_date.clone());
	put(&mut map, "progressPercent", goal.progress_percent);
	w.amount(&mut map, "suggestedMonthly", goal.suggested_monthly);
	put(&mut map, "monthsLeft", goal.months_left);
	put(&mut map, "pace", goal.pace);
	Value::Object(map)
}

fn bill(w: &Writer, bill: &Bill) -> Value {
	let mut map = Map::new();
	map.insert("billId".to_owned(), json!(bill.id));
	put(&mut map, "name", bill.name.clone());
	put(&mut map, "payee", named(&bill.payee_id, &bill.payee));
	map.insert("date".to_owned(), json!(bill.date));
	map.insert("status".to_owned(), json!(bill.status));
	put(&mut map, "missedCount", bill.missed_count);
	if !w.percent() {
		map.insert(
			"amount".to_owned(),
			bill.amount
				.map_or(Value::Null, |money| json!(w.0.amount(money))),
		);
	}
	put(&mut map, "amountKind", bill.amount_kind);
	map.insert("direction".to_owned(), json!(bill.direction));
	map.insert("filedAs".to_owned(), json!(bill.filed_as));
	put(&mut map, "account", named(&bill.account_id, &bill.account));
	map.insert("autoPost".to_owned(), json!(bill.auto_post));
	put(
		&mut map,
		"transfersTo",
		bill.transfers_to
			.as_ref()
			.map(|other| counterpart(other, true)),
	);
	Value::Object(map)
}

fn net_profit(w: &Writer, month: &NetProfitMonth) -> Result<Value, CoreError> {
	let base = month.income;
	let mut map = Map::new();
	map.insert("month".to_owned(), json!(month.month));
	map.insert("partial".to_owned(), json!(month.partial));
	w.amount(&mut map, "income", Some(base));
	w.figure(&mut map, "expenses", month.expenses, base)?;
	if month.interest_added != Money::ZERO {
		w.figure(&mut map, "interestAdded", month.interest_added, base)?;
	}
	w.figure(&mut map, "netProfit", month.net_profit, base)?;
	w.figure(&mut map, "debtPaydown", month.debt_paydown, base)?;
	w.figure(&mut map, "savings", month.savings, base)?;
	w.figure(&mut map, "netCashFlow", month.net_cash_flow, base)?;
	w.figure(&mut map, "unreviewed", month.unreviewed, base)?;
	Ok(Value::Object(map))
}

fn transactions(w: &Writer, transactions: &Transactions) -> Value {
	let mut map = Map::new();
	map.insert("truncated".to_owned(), json!(transactions.is_cut()));
	map.insert(
		"totalMatching".to_owned(),
		json!(transactions.total_matching),
	);
	map.insert("included".to_owned(), json!(transactions.rows.len()));
	map.insert(
		"requestedFrom".to_owned(),
		json!(transactions.requested_from),
	);
	map.insert(
		"effectiveFrom".to_owned(),
		json!(transactions.effective_from),
	);
	map.insert("to".to_owned(), json!(transactions.to));
	put(&mut map, "partialDay", transactions.partial_day.clone());
	map.insert(
		"rows".to_owned(),
		transactions.rows.iter().map(|item| row(w, item)).collect(),
	);
	Value::Object(map)
}

fn row(w: &Writer, row: &Row) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(row.id));
	map.insert("date".to_owned(), json!(row.date));
	map.insert("account".to_owned(), pair(&row.account_id, &row.account));
	w.amount(&mut map, "amount", Some(row.amount));
	if w.percent() {
		direction(&mut map, row.amount);
	}
	put(&mut map, "payee", named(&row.payee_id, &row.payee));
	map.insert(
		"category".to_owned(),
		named(&row.category_id, &row.category).unwrap_or(Value::Null),
	);
	put(&mut map, "kind", row.kind);
	put(&mut map, "leg", row.leg);
	map.insert("flags".to_owned(), json!(row.flags));
	put(&mut map, "notes", row.notes.clone());
	put(
		&mut map,
		"transferTo",
		row.transfer_to
			.as_ref()
			.map(|other| counterpart(other, false)),
	);
	put(&mut map, "adjustment", row.adjustment);
	if row.value_update {
		map.insert("valueUpdate".to_owned(), json!(true));
	}
	if row.estimate {
		map.insert("estimate".to_owned(), json!(true));
	}
	w.amount(&mut map, "splitDifference", row.split_difference);
	if !row.lines.is_empty() {
		map.insert(
			"lines".to_owned(),
			row.lines.iter().map(|item| line(w, item)).collect(),
		);
	}
	Value::Object(map)
}

fn line(w: &Writer, line: &Line) -> Value {
	let mut map = Map::new();
	w.amount(&mut map, "amount", Some(line.amount));
	if w.percent() {
		direction(&mut map, line.amount);
	}
	put(&mut map, "payee", named(&line.payee_id, &line.payee));
	map.insert(
		"category".to_owned(),
		named(&line.category_id, &line.category).unwrap_or(Value::Null),
	);
	put(&mut map, "kind", line.kind);
	put(&mut map, "leg", line.leg);
	map.insert("flags".to_owned(), json!(line.flags));
	if line.estimate {
		map.insert("estimate".to_owned(), json!(true));
	}
	put(&mut map, "notes", line.notes.clone());
	put(
		&mut map,
		"transferTo",
		line.transfer_to
			.as_ref()
			.map(|other| counterpart(other, false)),
	);
	Value::Object(map)
}
