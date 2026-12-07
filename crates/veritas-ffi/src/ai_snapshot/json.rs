use serde_json::{Map, Value, json};
use veritas_domain::Money;

use super::AiSnapshotAmounts;
use super::conventions;
use super::text::amount as amount_text;
use super::value::{
	Account, Bill, BudgetMonth, Counterpart, Envelope, EnvelopeGroup, FORMAT, Figures, Goal, Line,
	NetProfitMonth, Row, Snapshot, Transactions, VERSION,
};

fn put(map: &mut Map<String, Value>, key: &str, value: Option<impl Into<Value>>) {
	if let Some(value) = value {
		map.insert(key.to_owned(), value.into());
	}
}

struct Writer(AiSnapshotAmounts);

impl Writer {
	fn amount(&self, money: Money) -> Value {
		Value::String(amount_text(money, self.0))
	}

	fn optional(&self, money: Option<Money>) -> Option<Value> {
		money.map(|money| self.amount(money))
	}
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

fn counterpart(counterpart: &Counterpart) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(counterpart.id));
	map.insert("name".to_owned(), json!(counterpart.name));
	put(&mut map, "type", counterpart.kind);
	Value::Object(map)
}

pub(super) fn render(snapshot: &Snapshot) -> Result<String, serde_json::Error> {
	let w = Writer(snapshot.redaction.amounts);
	let mut root = Map::new();
	root.insert("format".to_owned(), json!(FORMAT));
	root.insert("version".to_owned(), json!(VERSION));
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
			.map(|item| account(&w, item))
			.collect(),
	);
	root.insert(
		"totals".to_owned(),
		json!({
			"assets": w.amount(snapshot.totals.assets),
			"liabilities": w.amount(snapshot.totals.liabilities),
			"netWorth": w.amount(snapshot.totals.net_worth),
		}),
	);
	root.insert(
		"months".to_owned(),
		snapshot.months.iter().map(|item| month(&w, item)).collect(),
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
			.collect(),
	);
	if let Some(list) = &snapshot.transactions {
		root.insert("transactions".to_owned(), transactions(&w, list));
	}
	serde_json::to_string_pretty(&Value::Object(root))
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
	}
	Value::Object(map)
}

fn account(w: &Writer, account: &Account) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(account.id));
	map.insert("name".to_owned(), json!(account.name));
	map.insert("type".to_owned(), json!(account.kind));
	put(&mut map, "label", account.label);
	map.insert("balance".to_owned(), w.amount(account.balance));
	map.insert("closed".to_owned(), json!(account.closed));
	map.insert("deleted".to_owned(), json!(account.deleted));
	Value::Object(map)
}

fn figures(w: &Writer, map: &mut Map<String, Value>, figures: &Figures) {
	match figures {
		Figures::Expense {
			budgeted,
			activity,
			available,
		} => {
			map.insert("budgeted".to_owned(), w.amount(*budgeted));
			map.insert("activity".to_owned(), w.amount(*activity));
			map.insert("available".to_owned(), w.amount(*available));
		}
		Figures::Income { received } => {
			map.insert("received".to_owned(), w.amount(*received));
		}
	}
}

fn month(w: &Writer, month: &BudgetMonth) -> Value {
	json!({
		"month": month.month,
		"toBudget": w.amount(month.to_budget),
		"budgetIncome": w.amount(month.budget_income),
		"fromLastMonth": w.amount(month.from_last_month),
		"overspentLastMonth": w.amount(month.overspent_last_month),
		"budgeted": w.amount(month.budgeted),
		"forNextMonth": w.amount(month.for_next_month),
		"activity": w.amount(month.activity),
		"available": w.amount(month.available),
		"groups": month.groups.iter().map(|item| group(w, item)).collect::<Vec<_>>(),
	})
}

fn group(w: &Writer, group: &EnvelopeGroup) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(group.id));
	map.insert("name".to_owned(), json!(group.name));
	map.insert("hidden".to_owned(), json!(group.hidden));
	map.insert("isIncome".to_owned(), json!(group.is_income));
	figures(w, &mut map, &group.figures);
	map.insert(
		"envelopes".to_owned(),
		group
			.envelopes
			.iter()
			.map(|item| envelope(w, item))
			.collect(),
	);
	Value::Object(map)
}

fn envelope(w: &Writer, envelope: &Envelope) -> Value {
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
	figures(w, &mut map, &envelope.figures);
	Value::Object(map)
}

fn goal(w: &Writer, goal: &Goal) -> Value {
	let mut map = Map::new();
	map.insert("id".to_owned(), json!(goal.id));
	map.insert("categoryId".to_owned(), json!(goal.category_id));
	map.insert("name".to_owned(), json!(goal.name));
	map.insert("state".to_owned(), json!(goal.state));
	map.insert("target".to_owned(), w.amount(goal.target));
	put(&mut map, "reachedMonth", goal.reached_month.clone());
	put(&mut map, "closedMonth", goal.closed_month.clone());
	put(&mut map, "available", w.optional(goal.available));
	put(&mut map, "targetDate", goal.target_date.clone());
	put(&mut map, "progressPercent", goal.progress_percent);
	put(
		&mut map,
		"suggestedMonthly",
		w.optional(goal.suggested_monthly),
	);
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
	map.insert(
		"amount".to_owned(),
		w.optional(bill.amount).unwrap_or(Value::Null),
	);
	put(&mut map, "amountKind", bill.amount_kind);
	map.insert("direction".to_owned(), json!(bill.direction));
	put(&mut map, "account", named(&bill.account_id, &bill.account));
	map.insert("autoPost".to_owned(), json!(bill.auto_post));
	put(
		&mut map,
		"transfersTo",
		bill.transfers_to.as_ref().map(counterpart),
	);
	Value::Object(map)
}

fn net_profit(w: &Writer, month: &NetProfitMonth) -> Value {
	json!({
		"month": month.month,
		"partial": month.partial,
		"income": w.amount(month.income),
		"expenses": w.amount(month.expenses),
		"netProfit": w.amount(month.net_profit),
		"debtPaydown": w.amount(month.debt_paydown),
		"savings": w.amount(month.savings),
		"netCashFlow": w.amount(month.net_cash_flow),
		"unreviewed": w.amount(month.unreviewed),
	})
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
	map.insert("amount".to_owned(), w.amount(row.amount));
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
		row.transfer_to.as_ref().map(counterpart),
	);
	put(&mut map, "adjustment", row.adjustment);
	put(
		&mut map,
		"splitDifference",
		w.optional(row.split_difference),
	);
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
	map.insert("amount".to_owned(), w.amount(line.amount));
	put(&mut map, "payee", named(&line.payee_id, &line.payee));
	map.insert(
		"category".to_owned(),
		named(&line.category_id, &line.category).unwrap_or(Value::Null),
	);
	put(&mut map, "kind", line.kind);
	put(&mut map, "leg", line.leg);
	map.insert("flags".to_owned(), json!(line.flags));
	put(&mut map, "notes", line.notes.clone());
	put(
		&mut map,
		"transferTo",
		line.transfer_to.as_ref().map(counterpart),
	);
	Value::Object(map)
}
