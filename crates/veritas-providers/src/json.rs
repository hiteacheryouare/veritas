//! Veritas JSON, `veritas.export/1` (D86): the whole native model, documented
//! in docs/schemas/export-1.md. Amounts are decimal strings, dates are
//! `YYYY-MM-DD`, ids are the strings the budget holds, and a file with a
//! field or version this build doesn't know is refused.

use std::collections::BTreeMap;

use serde_json::{Map, Value};
use veritas_domain::{
	Account, AccountGroup, AccountIdentity, AccountKind, AccountMeta, BudgetCell, BudgetData,
	BudgetType, Cadence, Category, CategoryEmoji, CategoryGroup, CategoryKind, CategoryMeta,
	CategoryTemplates, ConditionsOp, CoreError, CustomReportRow, DashboardPage, Goal, GoalStatus,
	ImportSource, IncomeDelta, LoanPart, LoanPaymentPart, MigrationApplied, Payee, Rule, RuleStage,
	Scenario, ScenarioChange, ScenarioEvent, Schedule, ScheduleJsonPaths, ScheduleMeta, SettingKey,
	SplitRole, Tag, Transaction, TransactionId, TransactionMeta, Widget, WidgetOverride,
};
use veritas_domain::{
	AiProposal, AiProposalDecision, AssetValuation, BillOccurrence, BillPayment, Card, CardExpiry,
	CardKind, CardMove, Filing, FormatPrefs, Money, ProposalChangeKey, ProposalDecision,
	ProposalSource, ReportCard, ReportCardKind, ValuationCadence, ValuationSource,
};

use veritas_domain::{
	AccountId, AccountInterest, AccountRate, AddedInterest, CancelToken, CivilDate, HeldDays,
	InterestKind, InterestPeriod, InterestSpan, LoanMethod, LocalTime, MAX_LOAN_RATE_E8, PaidEvery,
	Pass, PeriodStatus, Posting, RateBasis, SavingsCompounding, SpanReason, UnpaidFigure,
};

use crate::plan::{ImportPlan, Loss, LossKind, PlanContent};
use crate::text::{MAX_EXPORT_BYTES, decode_up_to};
use crate::wire::{
	Bytes, Get, Put, Wire, bad, base64_encode, check_keys, field, keyed_get, keyed_put, object,
	text, values_get, values_put, wire_enum, wire_struct,
};
use crate::{
	ExportArtifact, ExportOptions, ExportProvider, ExportScope, ImportError, ImportInput,
	ImportOptions, ImportProvider, ProviderId, Sniff,
};

pub const EXPORT_VERSION: u32 = 1;
const SCHEMA_NAME: &str = "veritas.export";

pub struct JsonExport;
pub struct JsonImport;

wire_enum!(BudgetType {
	BudgetType::Envelope => "envelope",
	BudgetType::Tracking => "tracking",
});
wire_enum!(RuleStage {
	RuleStage::Pre => "pre",
	RuleStage::Default => "default",
	RuleStage::Post => "post",
});
wire_enum!(ConditionsOp {
	ConditionsOp::And => "and",
	ConditionsOp::Or => "or",
});
wire_enum!(AccountKind {
	AccountKind::Asset => "asset",
	AccountKind::Liability => "liability",
});
wire_enum!(CategoryKind {
	CategoryKind::Income => "income",
	CategoryKind::Expense => "expense",
	CategoryKind::DebtPrincipal => "debt_principal",
	CategoryKind::Savings => "savings",
});
/// A file from before valuations has no cadence, which is `off`.
impl Wire for ValuationCadence {
	fn put(&self) -> Put {
		Ok(Value::String(self.stored().to_owned()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		ValuationCadence::from_stored(text(value, path)?).ok_or_else(|| {
			bad(
				path,
				"one of \"off\", \"monthly\", \"quarterly\", \"yearly\"",
			)
		})
	}

	fn absent() -> Option<Self> {
		Some(ValuationCadence::Off)
	}
}
wire_enum!(ValuationSource {
	ValuationSource::Manual => "manual",
	ValuationSource::Statement => "statement",
	ValuationSource::Import => "import",
});
wire_enum!(GoalStatus {
	GoalStatus::Active => "active",
	GoalStatus::Reached => "reached",
	GoalStatus::Closed => "closed",
});
wire_enum!(LoanPart {
	LoanPart::Interest => "interest",
	LoanPart::Escrow => "escrow",
	LoanPart::Fees => "fees",
});

impl Wire for SettingKey {
	fn put(&self) -> Put {
		Ok(Value::String(self.id().to_owned()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		SettingKey::parse(text(value, path)?).ok_or_else(|| bad(path, "a setting Veritas knows"))
	}
}

wire_struct!(Account {
	id,
	name,
	off_budget,
	closed,
	group,
	sort_order,
	tombstone,
	last_reconciled
});
wire_struct!(AccountGroup {
	id,
	name,
	sort_order,
	tombstone
});
wire_struct!(CategoryGroup {
	id,
	name,
	is_income,
	hidden,
	sort_order,
	tombstone
});
wire_struct!(Category {
	id,
	name,
	group,
	is_income,
	hidden,
	sort_order,
	tombstone
});
wire_struct!(Payee {
	id,
	name,
	transfer_account,
	favorite,
	learn_categories,
	tombstone
});
wire_struct!(Transaction {
	id,
	account,
	date,
	amount,
	payee,
	imported_payee,
	category,
	notes,
	cleared,
	reconciled,
	split,
	transfer,
	schedule,
	starting_balance,
	sort_order,
	tombstone,
	split_error
});
wire_struct!(BudgetCell {
	month,
	category,
	budgeted,
	carryover,
	goal,
	long_goal
});
wire_struct!(Rule {
	id,
	stage,
	conditions_op,
	conditions_json,
	actions_json,
	tombstone
});
wire_struct!(Schedule {
	id,
	name,
	rule,
	posts_transaction,
	completed,
	next_date,
	tombstone
});
wire_struct!(Tag {
	id,
	name,
	color,
	description,
	hidden,
	tombstone
});
wire_struct!(CategoryMeta {
	kind,
	tax_bucket,
	archived_on
});
wire_struct!(AccountMeta {
	kind,
	loan_payment,
	loan_payment_day,
	lender,
	label,
	valuation_cadence
});
wire_struct!(AssetValuation {
	id,
	account,
	date,
	value,
	source,
	note,
	needs_review,
	previous_value,
	release,
	created_at
});
wire_enum!(CardKind {
	CardKind::Gift => "gift",
	CardKind::Transit => "transit",
	CardKind::Credit => "credit",
	CardKind::Debit => "debit",
});

impl Wire for CardExpiry {
	fn put(&self) -> Put {
		Ok(Value::String(self.stored()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		CardExpiry::from_stored(text(value, path)?)
			.ok_or_else(|| bad(path, "a date written YYYY-MM or YYYY-MM-DD"))
	}
}

impl Wire for Card {
	fn put(&self) -> Put {
		Ok(object_of([
			("id", self.id.put()?),
			("kind", self.kind.put()?),
			("account", self.account.put()?),
			("name", self.name.put()?),
			("design", self.design.put()?),
			("colorway", self.colorway.put()?),
			(
				"picture",
				self.shareable_picture().cloned().map(Bytes).put()?,
			),
			("expiry", self.expiry.put()?),
			("sort_order", self.sort_order.put()?),
			("envelope", self.envelope.put()?),
			("follows_purchases", self.follows_purchases.put()?),
			("last_four", self.last_four.put()?),
			("name_on_card", self.name_on_card.put()?),
			("put_away_on", self.put_away_on.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&[
				"id",
				"kind",
				"account",
				"name",
				"design",
				"colorway",
				"picture",
				"expiry",
				"sort_order",
				"envelope",
				"follows_purchases",
				"last_four",
				"name_on_card",
				"put_away_on",
			],
			path,
		)?;
		let picture: Option<Bytes> = field(o, "picture", path)?;
		let card = Card {
			id: field(o, "id", path)?,
			kind: field(o, "kind", path)?,
			account: field(o, "account", path)?,
			name: field(o, "name", path)?,
			design: field(o, "design", path)?,
			colorway: field(o, "colorway", path)?,
			picture: picture.map(|bytes| bytes.0),
			expiry: field(o, "expiry", path)?,
			sort_order: field(o, "sort_order", path)?,
			envelope: field(o, "envelope", path)?,
			follows_purchases: field(o, "follows_purchases", path)?,
			last_four: field(o, "last_four", path)?,
			name_on_card: field(o, "name_on_card", path)?,
			put_away_on: field(o, "put_away_on", path)?,
		};
		match card.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(card),
		}
	}
}

wire_struct!(CardMove {
	transaction,
	account,
	other_account,
	envelope,
	other,
	month,
	amount,
	owed
});
wire_struct!(TransactionMeta {
	adjustment,
	needs_actual
});
wire_struct!(BillPayment {
	transaction,
	bill,
	date,
	through,
	undivided
});

impl Wire for BillOccurrence {
	fn put(&self) -> Put {
		Ok(object_of([
			("bill", self.bill.put()?),
			("date", self.date.put()?),
			("amount", self.amount.put()?),
			("paid_from", self.paid_from.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(o, &["bill", "date", "amount", "paid_from"], path)?;
		let occurrence = BillOccurrence {
			bill: field(o, "bill", path)?,
			date: field(o, "date", path)?,
			amount: field(o, "amount", path)?,
			paid_from: field(o, "paid_from", path)?,
		};
		match occurrence.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(occurrence),
		}
	}
}

wire_struct!(LoanPaymentPart {
	id,
	payment,
	line,
	part,
	loan,
	computed,
	tombstone
});
wire_enum!(RateBasis {
	RateBasis::Nominal => "nominal",
	RateBasis::Apy => "apy",
});
wire_enum!(Posting {
	Posting::Ask => "ask",
	Posting::Auto => "auto",
});
wire_enum!(PaidEvery {
	PaidEvery::Month => "monthly",
	PaidEvery::Quarter => "quarterly",
});
wire_enum!(SavingsCompounding {
	SavingsCompounding::Daily => "daily",
	SavingsCompounding::WhenPaid => "when_paid",
});
wire_enum!(AddedInterest {
	AddedInterest::Simple => "simple",
	AddedInterest::Capitalizing => "capitalizing",
});
wire_enum!(LoanMethod {
	LoanMethod::Monthly => "monthly",
	LoanMethod::Daily365 => "daily_365",
	LoanMethod::Daily36525 => "daily_36525",
});
wire_enum!(SpanReason {
	SpanReason::NotPaying => "not_paying",
	SpanReason::WholeTransfers => "whole_transfers",
});
wire_enum!(PeriodStatus {
	PeriodStatus::Booked => "booked",
	PeriodStatus::Rejected => "rejected",
	PeriodStatus::Held => "held",
});

impl Wire for AccountRate {
	fn put(&self) -> Put {
		Ok(object_of([
			("account", self.account.put()?),
			("from", self.from.put()?),
			("rate_e8", self.rate_e8.put()?),
			("basis", self.basis.put()?),
			("waives_unpaid", self.waives_unpaid.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&["account", "from", "rate_e8", "basis", "waives_unpaid"],
			path,
		)?;
		let rate_e8: i64 = field(o, "rate_e8", path)?;
		if !(0..=MAX_LOAN_RATE_E8).contains(&rate_e8) {
			return Err(bad(&format!("{path}.rate_e8"), "0 to 1000000000"));
		}
		Ok(AccountRate {
			account: field(o, "account", path)?,
			from: field(o, "from", path)?,
			rate_e8,
			basis: field(o, "basis", path)?,
			waives_unpaid: field(o, "waives_unpaid", path)?,
		})
	}
}

/// A balance the person gave us, under its own amount and date fields.
fn balance_get(o: &Map<String, Value>, name: &str, path: &str) -> Get<Option<(CivilDate, Money)>> {
	let on: Option<CivilDate> = field(o, &format!("{name}_on"), path)?;
	let amount: Option<Money> = field(o, name, path)?;
	Ok(on.zip(amount))
}

impl Wire for AccountInterest {
	fn put(&self) -> Put {
		let mut out = vec![
			("account", self.account.put()?),
			("active", self.active.put()?),
		];
		match &self.kind {
			InterestKind::Savings {
				posting,
				paid_every,
				compounding,
				category,
			} => out.extend([
				("posting", posting.put()?),
				("paid_every", paid_every.put()?),
				("compounding", compounding.put()?),
				("category", category.put()?),
			]),
			InterestKind::Loan { method, added } => {
				out.extend([("loan_method", method.put()?), ("added", added.put()?)]);
			}
		}
		out.extend([
			("interest_day", self.interest_day.put()?),
			("accrue_from", self.accrue_from.put()?),
			("periods_from", self.periods_from.put()?),
			("unpaid_asked_on", self.unpaid_asked_on.put()?),
			("rate_check_months", self.rate_check_months.put()?),
			("rate_confirmed_on", self.rate_confirmed_on.put()?),
			("remind_on", self.remind_on.put()?),
			(
				"known_balance",
				self.known_balance.map(|(_, amount)| amount).put()?,
			),
			(
				"known_balance_on",
				self.known_balance.map(|(on, _)| on).put()?,
			),
			(
				"earlier_balance",
				self.earlier_balance.map(|(_, amount)| amount).put()?,
			),
			(
				"earlier_balance_on",
				self.earlier_balance.map(|(on, _)| on).put()?,
			),
			("last_paid_on", self.last_paid.put()?),
			("first_due_on", self.first_due.put()?),
			("interest_included_through", self.included_through.put()?),
			("set_up_paid_on", self.set_up_paid.put()?),
		]);
		Ok(Value::Object(
			out.into_iter()
				.map(|(key, value)| (key.to_owned(), value))
				.collect(),
		))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		const SHARED: [&str; 17] = [
			"account",
			"active",
			"interest_day",
			"accrue_from",
			"periods_from",
			"unpaid_asked_on",
			"rate_check_months",
			"rate_confirmed_on",
			"remind_on",
			"known_balance",
			"known_balance_on",
			"earlier_balance",
			"earlier_balance_on",
			"last_paid_on",
			"first_due_on",
			"interest_included_through",
			"set_up_paid_on",
		];
		let o = object(value, path)?;
		let method: Option<LoanMethod> = field(o, "loan_method", path)?;
		let own: &[&str] = match method {
			Some(_) => &["loan_method", "added"],
			None => &["posting", "paid_every", "compounding", "category"],
		};
		check_keys(o, &[&SHARED, own].concat(), path)?;
		let settings = AccountInterest {
			account: field(o, "account", path)?,
			active: field(o, "active", path)?,
			kind: match method {
				Some(method) => InterestKind::Loan {
					method,
					added: field(o, "added", path)?,
				},
				None => InterestKind::Savings {
					posting: field(o, "posting", path)?,
					paid_every: field(o, "paid_every", path)?,
					compounding: field(o, "compounding", path)?,
					category: field(o, "category", path)?,
				},
			},
			interest_day: field(o, "interest_day", path)?,
			accrue_from: field(o, "accrue_from", path)?,
			periods_from: field(o, "periods_from", path)?,
			unpaid_asked_on: field(o, "unpaid_asked_on", path)?,
			rate_check_months: field(o, "rate_check_months", path)?,
			rate_confirmed_on: field(o, "rate_confirmed_on", path)?,
			remind_on: field(o, "remind_on", path)?,
			known_balance: balance_get(o, "known_balance", path)?,
			earlier_balance: balance_get(o, "earlier_balance", path)?,
			last_paid: field(o, "last_paid_on", path)?,
			first_due: field(o, "first_due_on", path)?,
			included_through: field(o, "interest_included_through", path)?,
			set_up_paid: field(o, "set_up_paid_on", path)?,
		};
		match settings.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(settings),
		}
	}
}

impl Wire for InterestSpan {
	fn put(&self) -> Put {
		Ok(object_of([
			("account", self.account.put()?),
			("from", self.from.put()?),
			("until", self.until.put()?),
			("capitalizes_on", self.capitalizes_on.put()?),
			("reason", self.reason.put()?),
			("asked_paying", self.asked_paying.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&[
				"account",
				"from",
				"until",
				"capitalizes_on",
				"reason",
				"asked_paying",
			],
			path,
		)?;
		let span = InterestSpan {
			account: field(o, "account", path)?,
			from: field(o, "from", path)?,
			until: field(o, "until", path)?,
			capitalizes_on: field(o, "capitalizes_on", path)?,
			reason: field(o, "reason", path)?,
			asked_paying: field(o, "asked_paying", path)?,
		};
		match span.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(span),
		}
	}
}

impl Wire for InterestPeriod {
	fn put(&self) -> Put {
		Ok(object_of([
			("account", self.account.put()?),
			("start", self.start.put()?),
			("end", self.end.put()?),
			("status", self.status.put()?),
			("transaction", self.transaction.put()?),
			("computed", self.computed.put()?),
			("holds_from", self.holds.map(|days| days.from).put()?),
			("holds_through", self.holds.map(|days| days.through).put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&[
				"account",
				"start",
				"end",
				"status",
				"transaction",
				"computed",
				"holds_from",
				"holds_through",
			],
			path,
		)?;
		let period = InterestPeriod {
			account: field(o, "account", path)?,
			start: field(o, "start", path)?,
			end: field(o, "end", path)?,
			status: field(o, "status", path)?,
			transaction: field(o, "transaction", path)?,
			computed: field(o, "computed", path)?,
			holds: match (
				field(o, "holds_from", path)?,
				field(o, "holds_through", path)?,
			) {
				(Some(from), Some(through)) => Some(HeldDays { from, through }),
				(None, None) => None,
				_ => {
					let half = "it says where the days it holds start or end, but not both";
					return Err(ImportError::Malformed(format!("{path}: {half}.")));
				}
			},
		};
		match period.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(period),
		}
	}
}

impl Wire for UnpaidFigure {
	fn put(&self) -> Put {
		Ok(object_of([
			("id", self.id.put()?),
			("account", self.account.put()?),
			("never_paid", self.never_paid.put()?),
			("day", self.day.put()?),
			("figure", self.figure.put()?),
			("status", self.status.put()?),
			("computed", self.computed.put()?),
			("transaction", self.transaction.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&[
				"id",
				"account",
				"never_paid",
				"day",
				"figure",
				"status",
				"computed",
				"transaction",
			],
			path,
		)?;
		let figure = UnpaidFigure {
			id: field(o, "id", path)?,
			account: field(o, "account", path)?,
			never_paid: field(o, "never_paid", path)?,
			day: field(o, "day", path)?,
			figure: field(o, "figure", path)?,
			status: field(o, "status", path)?,
			computed: field(o, "computed", path)?,
			transaction: field(o, "transaction", path)?,
		};
		match figure.problem() {
			Some(problem) => Err(ImportError::Malformed(format!("{path}: {problem}."))),
			None => Ok(figure),
		}
	}
}

wire_struct!(ScheduleJsonPaths {
	payee,
	account,
	amount,
	date
});
wire_enum!(Filing {
	Filing::Bill => "bill",
	Filing::Paycheck => "paycheck",
	Filing::Scheduled => "scheduled",
});

impl Wire for ScheduleMeta {
	fn put(&self) -> Put {
		Ok(object_of([
			("paused", self.paused.put()?),
			("display_name", self.display_name.put()?),
			("icon", self.icon.put()?),
			("image", self.image.clone().map(Bytes).put()?),
			("filed_as", self.filed_as.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(
			o,
			&["paused", "display_name", "icon", "image", "filed_as"],
			path,
		)?;
		let image: Option<Bytes> = field(o, "image", path)?;
		Ok(ScheduleMeta {
			paused: field(o, "paused", path)?,
			display_name: field(o, "display_name", path)?,
			icon: field(o, "icon", path)?,
			image: image.map(|bytes| bytes.0),
			filed_as: field(o, "filed_as", path)?,
		})
	}
}
const FORMAT_KEYS: [&str; 5] = [
	"number_format",
	"hide_fraction",
	"currency_code",
	"symbol_position",
	"symbol_space",
];

/// The file holds the `hideFraction` row's text, `null` for no row, so a stored
/// `false` comes back as a row and not as no row. Whether the fraction is
/// hidden is derived from it, on only for `true`, as Actual reads it.
impl Wire for FormatPrefs {
	fn put(&self) -> Put {
		let mut object = Map::new();
		object.insert("number_format".to_owned(), self.number_format.put()?);
		object.insert("hide_fraction".to_owned(), self.hide_fraction_pref.put()?);
		object.insert("currency_code".to_owned(), self.currency_code.put()?);
		object.insert("symbol_position".to_owned(), self.symbol_position.put()?);
		object.insert("symbol_space".to_owned(), self.symbol_space.put()?);
		Ok(Value::Object(object))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let object = object(value, path)?;
		check_keys(object, &FORMAT_KEYS, path)?;
		let hide_fraction_pref: Option<String> = field(object, "hide_fraction", path)?;
		Ok(FormatPrefs {
			number_format: field(object, "number_format", path)?,
			hide_fraction: hide_fraction_pref.as_deref() == Some("true"),
			hide_fraction_pref,
			currency_code: field(object, "currency_code", path)?,
			symbol_position: field(object, "symbol_position", path)?,
			symbol_space: field(object, "symbol_space", path)?,
		})
	}
}
wire_struct!(Goal {
	id,
	category,
	target,
	target_date,
	icon,
	color,
	status,
	reached_month,
	closed_month,
	released_to,
	released,
	activity_seen_through,
	activity_seen_total,
	close_month_dismissed_available
});
wire_struct!(CustomReportRow {
	id,
	name,
	start_date,
	end_date,
	date_static,
	date_range,
	mode,
	group_by,
	balance_type,
	show_empty,
	show_offbudget,
	show_hidden,
	show_uncategorized,
	selected_categories,
	graph_type,
	conditions,
	conditions_op,
	metadata,
	interval,
	color_scheme,
	tombstone,
	include_current,
	sort_by,
	trim_intervals,
	show_trend_lines
});
wire_struct!(DashboardPage {
	id,
	name,
	tombstone,
	sort_order
});
wire_struct!(Widget {
	id,
	kind,
	width,
	height,
	x,
	y,
	meta,
	page,
	tombstone
});
wire_struct!(Scenario {
	id,
	name,
	sort_order,
	created_at,
	events
});
wire_struct!(ScenarioEvent { id, change });
wire_enum!(ProposalSource {
	ProposalSource::Paste => "paste",
	ProposalSource::File => "file",
	ProposalSource::Bridge => "bridge",
});
wire_struct!(AiProposal {
	id,
	source,
	received_at,
	text
});
wire_enum!(ProposalDecision {
	ProposalDecision::Approved => "approved",
	ProposalDecision::Rejected => "rejected",
});
wire_struct!(ProposalChangeKey { proposal, change });
wire_struct!(AiProposalDecision { key, decision });
wire_enum!(ReportCardKind {
	ReportCardKind::MoneyWent => "money-went",
	ReportCardKind::NetProfit => "net-profit",
	ReportCardKind::DebtPaydown => "debt-paydown",
	ReportCardKind::Bills => "bills",
	ReportCardKind::Goals => "goals",
});
wire_struct!(ReportCard {
	id,
	page,
	kind,
	x,
	y,
	width,
	height,
	name,
	period,
	tombstone
});
wire_struct!(WidgetOverride {
	widget,
	native_type,
	native_meta,
	fingerprint
});
wire_struct!(MigrationApplied { key, prior });
wire_struct!(CategoryTemplates {
	goal_def,
	template_settings
});
wire_struct!(CategoryEmoji { emoji });
wire_struct!(ImportSource {
	provider,
	account,
	external_id,
	fingerprint,
	batch
});

/// `{ "role": "none" | "parent" | "child", "parent": id or null }`.
impl Wire for SplitRole {
	fn put(&self) -> Put {
		let (role, parent) = match self {
			SplitRole::None => ("none", Value::Null),
			SplitRole::Parent => ("parent", Value::Null),
			SplitRole::Child { parent } => ("child", parent.put()?),
		};
		Ok(object_of([
			("role", Value::String(role.to_owned())),
			("parent", parent),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(o, &["role", "parent"], path)?;
		let role: String = field(o, "role", path)?;
		let parent: Option<TransactionId> = field(o, "parent", path)?;
		match (role.as_str(), parent) {
			("none", None) => Ok(SplitRole::None),
			("parent", None) => Ok(SplitRole::Parent),
			("child", Some(parent)) => Ok(SplitRole::Child { parent }),
			_ => Err(bad(
				path,
				"a split role: none, parent, or child with its parent's id",
			)),
		}
	}
}

impl Wire for AccountIdentity {
	fn put(&self) -> Put {
		Ok(object_of([
			("emoji", self.emoji.put()?),
			("logo", self.logo.put()?),
			("image", self.image.clone().map(Bytes).put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(o, &["emoji", "logo", "image"], path)?;
		let image: Option<Bytes> = field(o, "image", path)?;
		Ok(AccountIdentity {
			emoji: field(o, "emoji", path)?,
			logo: field(o, "logo", path)?,
			image: image.map(|bytes| bytes.0),
		})
	}
}

impl Wire for Cadence {
	fn put(&self) -> Put {
		let (unit, every) = match self {
			Cadence::EveryMonths(n) => ("months", *n),
			Cadence::EveryWeeks(n) => ("weeks", *n),
		};
		Ok(object_of([
			("unit", Value::String(unit.to_owned())),
			("every", every.put()?),
		]))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(o, &["unit", "every"], path)?;
		let unit: String = field(o, "unit", path)?;
		let every: u32 = field(o, "every", path)?;
		match unit.as_str() {
			"months" => Ok(Cadence::EveryMonths(every)),
			"weeks" => Ok(Cadence::EveryWeeks(every)),
			_ => Err(bad(path, "a cadence in months or weeks")),
		}
	}
}

impl Wire for IncomeDelta {
	fn put(&self) -> Put {
		Ok(match self {
			IncomeDelta::Amount(amount) => object_of([
				("kind", Value::String("amount".to_owned())),
				("amount", amount.put()?),
				("basis_points", Value::Null),
			]),
			IncomeDelta::Percent(bp) => object_of([
				("kind", Value::String("percent".to_owned())),
				("amount", Value::Null),
				("basis_points", bp.put()?),
			]),
		})
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		check_keys(o, &["kind", "amount", "basis_points"], path)?;
		let kind: String = field(o, "kind", path)?;
		let amount: Option<Money> = field(o, "amount", path)?;
		let bp: Option<i64> = field(o, "basis_points", path)?;
		match (kind.as_str(), amount, bp) {
			("amount", Some(amount), None) => Ok(IncomeDelta::Amount(amount)),
			("percent", None, Some(bp)) => Ok(IncomeDelta::Percent(bp)),
			_ => Err(bad(path, "an income change by amount or by percent")),
		}
	}
}

fn object_of<const N: usize>(fields: [(&str, Value); N]) -> Value {
	Value::Object(
		fields
			.into_iter()
			.map(|(key, value)| (key.to_owned(), value))
			.collect::<Map<_, _>>(),
	)
}

impl Wire for ScenarioChange {
	fn put(&self) -> Put {
		let kind = |name: &str| Value::String(name.to_owned());
		Ok(match self {
			ScenarioChange::OneTime {
				date,
				account,
				category,
				amount,
			} => object_of([
				("kind", kind("one_time")),
				("date", date.put()?),
				("account", account.put()?),
				("category", category.put()?),
				("amount", amount.put()?),
			]),
			ScenarioChange::OneTimeTransfer {
				date,
				from,
				to,
				amount,
			} => object_of([
				("kind", kind("one_time_transfer")),
				("date", date.put()?),
				("from", from.put()?),
				("to", to.put()?),
				("amount", amount.put()?),
			]),
			ScenarioChange::Recurring {
				start,
				end_month,
				cadence,
				account,
				category,
				amount,
			} => object_of([
				("kind", kind("recurring")),
				("start", start.put()?),
				("end_month", end_month.put()?),
				("cadence", cadence.put()?),
				("account", account.put()?),
				("category", category.put()?),
				("amount", amount.put()?),
			]),
			ScenarioChange::CategoryPercent {
				category,
				percent_bp,
				start_month,
				end_month,
			} => object_of([
				("kind", kind("category_percent")),
				("category", category.put()?),
				("percent_bp", percent_bp.put()?),
				("start_month", start_month.put()?),
				("end_month", end_month.put()?),
			]),
			ScenarioChange::IncomeChange {
				account,
				category,
				change,
				start_month,
				end_month,
			} => object_of([
				("kind", kind("income_change")),
				("account", account.put()?),
				("category", category.put()?),
				("change", change.put()?),
				("start_month", start_month.put()?),
				("end_month", end_month.put()?),
			]),
			ScenarioChange::GoalContribution {
				goal,
				amount,
				start_month,
				end_month,
			} => object_of([
				("kind", kind("goal_contribution")),
				("goal", goal.put()?),
				("amount", amount.put()?),
				("start_month", start_month.put()?),
				("end_month", end_month.put()?),
			]),
		})
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let o = object(value, path)?;
		let kind: String = field(o, "kind", path)?;
		let known = |names: &[&str]| check_keys(o, names, path);
		match kind.as_str() {
			"one_time" => {
				known(&["kind", "date", "account", "category", "amount"])?;
				Ok(ScenarioChange::OneTime {
					date: field(o, "date", path)?,
					account: field(o, "account", path)?,
					category: field(o, "category", path)?,
					amount: field(o, "amount", path)?,
				})
			}
			"one_time_transfer" => {
				known(&["kind", "date", "from", "to", "amount"])?;
				Ok(ScenarioChange::OneTimeTransfer {
					date: field(o, "date", path)?,
					from: field(o, "from", path)?,
					to: field(o, "to", path)?,
					amount: field(o, "amount", path)?,
				})
			}
			"recurring" => {
				known(&[
					"kind",
					"start",
					"end_month",
					"cadence",
					"account",
					"category",
					"amount",
				])?;
				Ok(ScenarioChange::Recurring {
					start: field(o, "start", path)?,
					end_month: field(o, "end_month", path)?,
					cadence: field(o, "cadence", path)?,
					account: field(o, "account", path)?,
					category: field(o, "category", path)?,
					amount: field(o, "amount", path)?,
				})
			}
			"category_percent" => {
				known(&["kind", "category", "percent_bp", "start_month", "end_month"])?;
				Ok(ScenarioChange::CategoryPercent {
					category: field(o, "category", path)?,
					percent_bp: field(o, "percent_bp", path)?,
					start_month: field(o, "start_month", path)?,
					end_month: field(o, "end_month", path)?,
				})
			}
			"income_change" => {
				known(&[
					"kind",
					"account",
					"category",
					"change",
					"start_month",
					"end_month",
				])?;
				Ok(ScenarioChange::IncomeChange {
					account: field(o, "account", path)?,
					category: field(o, "category", path)?,
					change: field(o, "change", path)?,
					start_month: field(o, "start_month", path)?,
					end_month: field(o, "end_month", path)?,
				})
			}
			"goal_contribution" => {
				known(&["kind", "goal", "amount", "start_month", "end_month"])?;
				Ok(ScenarioChange::GoalContribution {
					goal: field(o, "goal", path)?,
					amount: field(o, "amount", path)?,
					start_month: field(o, "start_month", path)?,
					end_month: field(o, "end_month", path)?,
				})
			}
			_ => Err(bad(path, "a scenario change Veritas knows")),
		}
	}
}

/// `(key, value)` rows for the maps whose values don't carry their own key.
fn pairs_put<K: Wire, V: Wire>(
	map: &BTreeMap<K, V>,
	key: &str,
	value: &str,
	cancel: &CancelToken,
) -> Put {
	let mut rows = Vec::with_capacity(map.len());
	for (k, v) in map {
		cancel.advance(1)?;
		rows.push(object_of([(key, k.put()?), (value, v.put()?)]));
	}
	Ok(Value::Array(rows))
}

fn pairs_get<K: Wire + Ord + Clone, V: Wire>(
	value: &Value,
	key: &str,
	value_name: &str,
	path: &str,
) -> Get<BTreeMap<K, V>> {
	let rows = value.as_array().ok_or_else(|| bad(path, "a list"))?;
	let mut map = BTreeMap::new();
	for (i, row) in rows.iter().enumerate() {
		let here = format!("{path}[{i}]");
		let o = object(row, &here)?;
		check_keys(o, &[key, value_name], &here)?;
		let k: K = field(o, key, &here)?;
		let v: V = field(o, value_name, &here)?;
		if map.insert(k.clone(), v).is_some() {
			return Err(ImportError::Malformed(format!(
				"{here} repeats an earlier row."
			)));
		}
	}
	Ok(map)
}

/// An export's settings without the ids Veritas no longer reads.
fn without_retired(settings: &Value) -> Value {
	match settings.as_array() {
		Some(rows) => Value::Array(
			rows.iter()
				.filter(|row| {
					!row.get("key")
						.and_then(Value::as_str)
						.is_some_and(|key| SettingKey::RETIRED.contains(&key))
				})
				.cloned()
				.collect(),
		),
		None => settings.clone(),
	}
}

/// An export's account details without the one rate an older one kept there,
/// and those rates, which each become the account's first (INT-2.3).
fn without_old_rates(account_meta: &Value, path: &str) -> Get<(Value, Vec<(AccountId, i64)>)> {
	let mut account_meta = account_meta.clone();
	let mut rates = Vec::new();
	for (i, row) in account_meta
		.as_array_mut()
		.into_iter()
		.flatten()
		.enumerate()
	{
		let here = format!("{path}[{i}]");
		let Some(o) = row.as_object_mut() else {
			continue;
		};
		let Some(rate) = o.remove("loan_rate_bps") else {
			continue;
		};
		let Some(bps) = Option::<i64>::get(&rate, &format!("{here}.loan_rate_bps"))? else {
			continue;
		};
		if o.get("kind").is_none_or(Value::is_null) {
			o.insert(
				"kind".to_owned(),
				AccountKind::Liability.put().unwrap_or_default(),
			);
		}
		if (0..=10_000).contains(&bps) {
			rates.push((field(o, "account", &here)?, bps));
		}
	}
	Ok((account_meta, rates))
}

/// Every field of `BudgetData`, written out so a new one can't be left out of
/// the export without this function failing to compile.
fn budget_put(data: &BudgetData, cancel: &CancelToken) -> Result<Map<String, Value>, CoreError> {
	let BudgetData {
		budget_type,
		accounts,
		account_groups,
		category_groups,
		categories,
		payees,
		transactions,
		budget_cells,
		holds,
		rules,
		schedules,
		tags,
		notes,
		category_mapping,
		payee_mapping,
		category_meta,
		account_meta,
		transaction_meta,
		loan_payment_parts,
		tax_tags,
		settings,
		schedule_json_paths,
		schedule_meta,
		format,
		goals,
		custom_reports,
		dashboard_pages,
		widgets,
		scenarios,
		widget_overrides,
		migration_applied,
		account_types,
		category_templates,
		account_identities,
		category_emoji,
		import_sources,
		asset_valuations,
		report_cards,
		statement_packets,
		pins,
		bill_occurrences,
		bill_payments,
		account_interest,
		account_rates,
		interest_spans,
		interest_periods,
		unpaid_figures,
		value_updates,
		local_time: _,
		ai_proposals,
		ai_decisions,
		// A card's number and PIN are in no `BudgetData`, so they can't be here (WAL-6.3).
		cards,
		card_moves,
	} = data;
	let mut out = Map::new();
	let mut add = |key: &str, value: Value| {
		out.insert(key.to_owned(), value);
	};
	add("budget_type", budget_type.put()?);
	add("accounts", values_put(accounts.values(), cancel)?);
	add(
		"account_groups",
		values_put(account_groups.values(), cancel)?,
	);
	add(
		"category_groups",
		values_put(category_groups.values(), cancel)?,
	);
	add("categories", values_put(categories.values(), cancel)?);
	add("payees", values_put(payees.values(), cancel)?);
	add(
		"transactions",
		values_put(
			transactions
				.values()
				.filter(|row| !value_updates.contains_key(&row.id)),
			cancel,
		)?,
	);
	cancel.advance(
		transactions
			.keys()
			.filter(|id| value_updates.contains_key(*id))
			.count() as u64,
	)?;
	add("budget_cells", values_put(budget_cells.values(), cancel)?);
	add("holds", pairs_put(holds, "month", "amount", cancel)?);
	add("rules", values_put(rules.values(), cancel)?);
	add("schedules", values_put(schedules.values(), cancel)?);
	add("tags", values_put(tags.values(), cancel)?);
	add("notes", pairs_put(notes, "id", "text", cancel)?);
	add(
		"category_mapping",
		pairs_put(category_mapping, "from", "to", cancel)?,
	);
	add(
		"payee_mapping",
		pairs_put(payee_mapping, "from", "to", cancel)?,
	);
	add(
		"category_meta",
		keyed_put(category_meta, "category", cancel)?,
	);
	add("account_meta", keyed_put(account_meta, "account", cancel)?);
	add(
		"transaction_meta",
		keyed_put(transaction_meta, "transaction", cancel)?,
	);
	add(
		"loan_payment_parts",
		values_put(loan_payment_parts.values(), cancel)?,
	);
	add("tax_tags", pairs_put(tax_tags, "tag", "bucket", cancel)?);
	add("settings", pairs_put(settings, "key", "value", cancel)?);
	add(
		"schedule_json_paths",
		keyed_put(schedule_json_paths, "schedule", cancel)?,
	);
	add(
		"schedule_meta",
		keyed_put(schedule_meta, "schedule", cancel)?,
	);
	add("format", format.put()?);
	add("goals", values_put(goals.values(), cancel)?);
	add(
		"custom_reports",
		values_put(custom_reports.values(), cancel)?,
	);
	add(
		"dashboard_pages",
		values_put(dashboard_pages.values(), cancel)?,
	);
	add("widgets", values_put(widgets.values(), cancel)?);
	add("scenarios", values_put(scenarios.values(), cancel)?);
	add(
		"widget_overrides",
		values_put(widget_overrides.values(), cancel)?,
	);
	add(
		"migration_applied",
		values_put(migration_applied.values(), cancel)?,
	);
	add(
		"account_types",
		pairs_put(account_types, "account", "type", cancel)?,
	);
	add(
		"category_templates",
		keyed_put(category_templates, "category", cancel)?,
	);
	add(
		"account_identities",
		keyed_put(account_identities, "account", cancel)?,
	);
	add(
		"category_emoji",
		keyed_put(category_emoji, "category", cancel)?,
	);
	add(
		"import_sources",
		keyed_put(import_sources, "transaction", cancel)?,
	);
	add(
		"asset_valuations",
		values_put(asset_valuations.values(), cancel)?,
	);
	add("report_cards", values_put(report_cards.values(), cancel)?);
	add(
		"statement_packets",
		pairs_put(statement_packets, "year", "content", cancel)?,
	);
	add("pins", pairs_put(pins, "pin", "position", cancel)?);
	add("ai_proposals", values_put(ai_proposals.values(), cancel)?);
	add("ai_decisions", values_put(ai_decisions.values(), cancel)?);
	add(
		"bill_occurrences",
		values_put(bill_occurrences.values(), cancel)?,
	);
	add("bill_payments", values_put(bill_payments.values(), cancel)?);
	add(
		"account_interest",
		values_put(account_interest.values(), cancel)?,
	);
	add("account_rates", values_put(account_rates.values(), cancel)?);
	add(
		"interest_spans",
		values_put(interest_spans.values(), cancel)?,
	);
	add(
		"interest_periods",
		values_put(interest_periods.values(), cancel)?,
	);
	add(
		"account_unpaid_figures",
		values_put(unpaid_figures.values(), cancel)?,
	);
	add("cards", values_put(cards.values(), cancel)?);
	add("card_moves", values_put(card_moves.values(), cancel)?);
	Ok(out)
}

const BUDGET_KEYS: &[&str] = &[
	"budget_type",
	"accounts",
	"account_groups",
	"category_groups",
	"categories",
	"payees",
	"transactions",
	"budget_cells",
	"holds",
	"rules",
	"schedules",
	"tags",
	"notes",
	"category_mapping",
	"payee_mapping",
	"category_meta",
	"account_meta",
	"transaction_meta",
	"loan_payment_parts",
	"tax_tags",
	"settings",
	"schedule_json_paths",
	"schedule_meta",
	"format",
	"goals",
	"custom_reports",
	"dashboard_pages",
	"widgets",
	"scenarios",
	"widget_overrides",
	"migration_applied",
	"account_types",
	"category_templates",
	"account_identities",
	"category_emoji",
	"import_sources",
	"asset_valuations",
	"report_cards",
	"statement_packets",
	"pins",
	"ai_proposals",
	"ai_decisions",
	"bill_occurrences",
	"bill_payments",
	"account_interest",
	"account_rates",
	"interest_spans",
	"interest_periods",
	"account_unpaid_figures",
	"cards",
	"card_moves",
];

fn budget_get(value: &Value, path: &str) -> Get<BudgetData> {
	let o = object(value, path)?;
	check_keys(o, BUDGET_KEYS, path)?;
	let at = |key: &str| -> Get<&Value> {
		o.get(key)
			.ok_or_else(|| ImportError::Malformed(format!("{path}.{key} is missing.")))
	};
	let here = |key: &str| format!("{path}.{key}");
	let (account_meta, old_rates) = without_old_rates(at("account_meta")?, &here("account_meta"))?;
	let mut account_rates = match o.get("account_rates") {
		Some(rows) => values_get(
			rows,
			|r: &AccountRate| (r.account.clone(), r.from),
			&here("account_rates"),
		)?,
		None => BTreeMap::new(),
	};
	for (account, bps) in old_rates {
		account_rates
			.entry((account.clone(), None))
			.or_insert_with(|| AccountRate::first(account, bps * 10_000));
	}
	let data = BudgetData {
		budget_type: field(o, "budget_type", path)?,
		accounts: values_get(
			at("accounts")?,
			|r: &Account| r.id.clone(),
			&here("accounts"),
		)?,
		account_groups: values_get(
			at("account_groups")?,
			|r: &AccountGroup| r.id.clone(),
			&here("account_groups"),
		)?,
		category_groups: values_get(
			at("category_groups")?,
			|r: &CategoryGroup| r.id.clone(),
			&here("category_groups"),
		)?,
		categories: values_get(
			at("categories")?,
			|r: &Category| r.id.clone(),
			&here("categories"),
		)?,
		payees: values_get(at("payees")?, |r: &Payee| r.id.clone(), &here("payees"))?,
		transactions: values_get(
			at("transactions")?,
			|r: &Transaction| r.id.clone(),
			&here("transactions"),
		)?,
		budget_cells: values_get(
			at("budget_cells")?,
			|r: &BudgetCell| (r.month, r.category.clone()),
			&here("budget_cells"),
		)?,
		holds: pairs_get(at("holds")?, "month", "amount", &here("holds"))?,
		rules: values_get(at("rules")?, |r: &Rule| r.id.clone(), &here("rules"))?,
		schedules: values_get(
			at("schedules")?,
			|r: &Schedule| r.id.clone(),
			&here("schedules"),
		)?,
		tags: values_get(at("tags")?, |r: &Tag| r.id.clone(), &here("tags"))?,
		notes: pairs_get(at("notes")?, "id", "text", &here("notes"))?,
		category_mapping: pairs_get(
			at("category_mapping")?,
			"from",
			"to",
			&here("category_mapping"),
		)?,
		payee_mapping: pairs_get(at("payee_mapping")?, "from", "to", &here("payee_mapping"))?,
		category_meta: keyed_get(at("category_meta")?, "category", &here("category_meta"))?,
		account_meta: keyed_get(&account_meta, "account", &here("account_meta"))?,
		transaction_meta: keyed_get(
			at("transaction_meta")?,
			"transaction",
			&here("transaction_meta"),
		)?,
		loan_payment_parts: values_get(
			at("loan_payment_parts")?,
			|r: &LoanPaymentPart| r.id.clone(),
			&here("loan_payment_parts"),
		)?,
		tax_tags: pairs_get(at("tax_tags")?, "tag", "bucket", &here("tax_tags"))?,
		settings: pairs_get(
			&without_retired(at("settings")?),
			"key",
			"value",
			&here("settings"),
		)?,
		schedule_json_paths: keyed_get(
			at("schedule_json_paths")?,
			"schedule",
			&here("schedule_json_paths"),
		)?,
		schedule_meta: keyed_get(at("schedule_meta")?, "schedule", &here("schedule_meta"))?,
		format: Wire::get(at("format")?, &here("format"))?,
		goals: values_get(at("goals")?, |r: &Goal| r.id.clone(), &here("goals"))?,
		custom_reports: values_get(
			at("custom_reports")?,
			|r: &CustomReportRow| r.id.clone(),
			&here("custom_reports"),
		)?,
		dashboard_pages: values_get(
			at("dashboard_pages")?,
			|r: &DashboardPage| r.id.clone(),
			&here("dashboard_pages"),
		)?,
		widgets: values_get(at("widgets")?, |r: &Widget| r.id.clone(), &here("widgets"))?,
		scenarios: values_get(
			at("scenarios")?,
			|r: &Scenario| r.id.clone(),
			&here("scenarios"),
		)?,
		widget_overrides: values_get(
			at("widget_overrides")?,
			|r: &WidgetOverride| r.widget.clone(),
			&here("widget_overrides"),
		)?,
		migration_applied: values_get(
			at("migration_applied")?,
			|r: &MigrationApplied| r.key.clone(),
			&here("migration_applied"),
		)?,
		account_types: pairs_get(
			at("account_types")?,
			"account",
			"type",
			&here("account_types"),
		)?,
		category_templates: keyed_get(
			at("category_templates")?,
			"category",
			&here("category_templates"),
		)?,
		account_identities: keyed_get(
			at("account_identities")?,
			"account",
			&here("account_identities"),
		)?,
		category_emoji: keyed_get(at("category_emoji")?, "category", &here("category_emoji"))?,
		import_sources: keyed_get(
			at("import_sources")?,
			"transaction",
			&here("import_sources"),
		)?,
		asset_valuations: match o.get("asset_valuations") {
			Some(rows) => values_get(
				rows,
				|r: &AssetValuation| r.id.clone(),
				&here("asset_valuations"),
			)?,
			None => BTreeMap::new(),
		},
		report_cards: match o.get("report_cards") {
			Some(rows) => values_get(rows, |r: &ReportCard| r.id.clone(), &here("report_cards"))?,
			None => BTreeMap::new(),
		},
		statement_packets: match o.get("statement_packets") {
			Some(rows) => pairs_get(rows, "year", "content", &here("statement_packets"))?,
			None => BTreeMap::new(),
		},
		pins: match o.get("pins") {
			Some(rows) => pairs_get(rows, "pin", "position", &here("pins"))?,
			None => BTreeMap::new(),
		},
		bill_occurrences: match o.get("bill_occurrences") {
			Some(rows) => values_get(
				rows,
				|r: &BillOccurrence| (r.bill.clone(), r.date),
				&here("bill_occurrences"),
			)?,
			None => BTreeMap::new(),
		},
		bill_payments: match o.get("bill_payments") {
			Some(rows) => values_get(
				rows,
				|r: &BillPayment| r.transaction.clone(),
				&here("bill_payments"),
			)?,
			None => BTreeMap::new(),
		},
		account_interest: match o.get("account_interest") {
			Some(rows) => values_get(
				rows,
				|r: &AccountInterest| r.account.clone(),
				&here("account_interest"),
			)?,
			None => BTreeMap::new(),
		},
		account_rates,
		interest_spans: match o.get("interest_spans") {
			Some(rows) => values_get(
				rows,
				|r: &InterestSpan| (r.account.clone(), r.from),
				&here("interest_spans"),
			)?,
			None => BTreeMap::new(),
		},
		interest_periods: match o.get("interest_periods") {
			Some(rows) => values_get(
				rows,
				|r: &InterestPeriod| (r.account.clone(), r.end),
				&here("interest_periods"),
			)?,
			None => BTreeMap::new(),
		},
		unpaid_figures: match o.get("account_unpaid_figures") {
			Some(rows) => values_get(
				rows,
				|r: &UnpaidFigure| (r.account.clone(), r.id.clone()),
				&here("account_unpaid_figures"),
			)?,
			None => BTreeMap::new(),
		},
		cards: match o.get("cards") {
			Some(rows) => values_get(rows, |r: &Card| r.id.clone(), &here("cards"))?,
			None => BTreeMap::new(),
		},
		card_moves: match o.get("card_moves") {
			Some(rows) => values_get(
				rows,
				|r: &CardMove| r.transaction.clone(),
				&here("card_moves"),
			)?,
			None => BTreeMap::new(),
		},
		value_updates: BTreeMap::new(),
		local_time: LocalTime::default(),
		ai_proposals: match o.get("ai_proposals") {
			Some(rows) => values_get(rows, |r: &AiProposal| r.id.clone(), &here("ai_proposals"))?,
			None => BTreeMap::new(),
		},
		ai_decisions: match o.get("ai_decisions") {
			Some(rows) => values_get(
				rows,
				|r: &AiProposalDecision| r.key.clone(),
				&here("ai_decisions"),
			)?,
			None => BTreeMap::new(),
		},
	};
	let mut rates = data.account_rates.values();
	if rates.any(|rate| rate.rate_e8 > data.max_rate_of(&rate.account)) {
		return Err(bad(
			&here("account_rates"),
			"rates up to 100000000 for savings",
		));
	}
	Ok(data)
}

/// How deep a table's list sits in the document: `budget`, then its name.
const TABLE_DEPTH: usize = 2;

/// What `serde_json::to_vec_pretty` writes, a row at a time.
fn pretty(document: &Value, cancel: &CancelToken) -> Result<Vec<u8>, CoreError> {
	let mut pass = cancel.last_pass(rows_within(document, 0));
	let mut out = Vec::new();
	push_pretty(&mut out, document, 0, &mut pass)?;
	pass.finish()?;
	Ok(out)
}

fn rows_within(value: &Value, depth: usize) -> usize {
	match value {
		Value::Object(fields) if depth < TABLE_DEPTH => fields
			.values()
			.map(|field| rows_within(field, depth + 1))
			.sum(),
		Value::Array(rows) if depth == TABLE_DEPTH => rows.len(),
		_ => 0,
	}
}

fn push_pretty(
	out: &mut Vec<u8>,
	value: &Value,
	depth: usize,
	pass: &mut Pass<'_>,
) -> Result<(), CoreError> {
	let failed =
		|error: serde_json::Error| CoreError::Internal(format!("JSON export failed: {error}"));
	let indent = |out: &mut Vec<u8>, depth: usize| out.resize(out.len() + depth * 2, b' ');
	match value {
		Value::Object(fields) if depth < TABLE_DEPTH && !fields.is_empty() => {
			for (at, (name, field)) in fields.iter().enumerate() {
				out.extend(if at == 0 { &b"{\n"[..] } else { b",\n" });
				indent(out, depth + 1);
				serde_json::to_writer(&mut *out, name).map_err(failed)?;
				out.extend(b": ");
				push_pretty(out, field, depth + 1, pass)?;
			}
			out.push(b'\n');
			indent(out, depth);
			out.push(b'}');
		}
		Value::Array(rows) if depth == TABLE_DEPTH && !rows.is_empty() => {
			for (at, row) in rows.iter().enumerate() {
				pass.step()?;
				out.extend(if at == 0 { &b"[\n"[..] } else { b",\n" });
				indent(out, depth + 1);
				push_pretty(out, row, depth + 1, pass)?;
			}
			out.push(b'\n');
			indent(out, depth);
			out.push(b']');
		}
		other => {
			let text = serde_json::to_vec_pretty(other).map_err(failed)?;
			for line in text.split_inclusive(|byte| *byte == b'\n') {
				out.extend(line);
				if line.ends_with(b"\n") {
					indent(out, depth);
				}
			}
		}
	}
	Ok(())
}

impl ExportProvider for JsonExport {
	fn id(&self) -> ProviderId {
		ProviderId::VERITAS_JSON
	}

	fn export_until(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
		cancel: &CancelToken,
	) -> Result<ExportArtifact, CoreError> {
		if !scope.is_whole() {
			return Err(CoreError::Invalid(
				"A JSON export always covers the whole budget.".to_owned(),
			));
		}
		let origin = options
			.include_actual_origin
			.then_some(options.actual_origin.as_deref())
			.flatten();
		let rows = data.row_count();
		cancel.expect(rows * 2);
		let document = object_of([
			(
				"schema",
				Value::String(format!("{SCHEMA_NAME}/{EXPORT_VERSION}")),
			),
			("budget", Value::Object(budget_put(data, cancel)?)),
			(
				"actual_origin",
				origin.map_or(Value::Null, |bytes| Value::String(base64_encode(bytes))),
			),
		]);
		let bytes = pretty(&document, cancel)?;
		let mut losses = vec![Loss::new(
			LossKind::CannotComeBack,
			1,
			"Veritas can't open this file, so for a copy you can bring back into Veritas, use Export to Actual.",
		)];
		if origin.is_none() && options.actual_origin.is_some() {
			losses.push(Loss::new(
				LossKind::ActualOnlyData,
				1,
				"Things only Actual uses aren't in this file: bank sync details, sync history, templates, and dashboard cards and rules of kinds we don't know.",
			));
		}
		losses.extend(crate::contents::json_review(
			data,
			options.can_revert,
			origin.is_some(),
		));
		Ok(ExportArtifact {
			file_name: "veritas-export.json".to_owned(),
			media_type: "application/json",
			bytes,
			losses,
		})
	}
}

impl ImportProvider for JsonImport {
	fn id(&self) -> ProviderId {
		ProviderId::VERITAS_JSON
	}

	fn sniff(&self, input: &ImportInput<'_>) -> Sniff {
		let head: String = input
			.bytes
			.iter()
			.take(1024)
			.map(|b| char::from(*b))
			.collect();
		if head.contains("\"veritas.export/") {
			Sniff::Yes
		} else if input.file_name.to_ascii_lowercase().ends_with(".json") {
			Sniff::Maybe("the file name ends in .json".to_owned())
		} else {
			Sniff::No
		}
	}

	fn parse(
		&self,
		input: &ImportInput<'_>,
		_options: &ImportOptions,
	) -> Result<ImportPlan, ImportError> {
		let decoded = decode_up_to(input.bytes, MAX_EXPORT_BYTES)?;
		let document: Value = serde_json::from_str(&decoded.text).map_err(|_| {
			ImportError::Malformed("The file isn't a Veritas JSON export.".to_owned())
		})?;
		let o = object(&document, "The file").map_err(|_| ImportError::Unrecognized {
			expected: "a Veritas JSON export",
		})?;
		let schema = o
			.get("schema")
			.and_then(Value::as_str)
			.ok_or(ImportError::Unrecognized {
				expected: "a Veritas JSON export",
			})?;
		let version = schema
			.strip_prefix(SCHEMA_NAME)
			.and_then(|rest| rest.strip_prefix('/'))
			.ok_or(ImportError::Unrecognized {
				expected: "a Veritas JSON export",
			})?;
		if version != EXPORT_VERSION.to_string() {
			return Err(ImportError::Unsupported(format!(
				"This export is version {version}, and this copy of Veritas reads version {EXPORT_VERSION}. If it came from a newer Veritas, update this one and try again."
			)));
		}
		check_keys(o, &["schema", "budget", "actual_origin"], "The file")?;
		let budget = o
			.get("budget")
			.ok_or_else(|| ImportError::Malformed("The file has no budget in it.".to_owned()))?;
		let data = budget_get(budget, "budget")?;
		let origin: Option<Bytes> = field(o, "actual_origin", "The file")?;
		Ok(ImportPlan {
			provider: ProviderId::VERITAS_JSON,
			content: PlanContent::Budget {
				data: Box::new(data),
				actual_origin: origin.map(|bytes| bytes.0),
			},
			losses: Vec::new(),
			open: Vec::new(),
			rejected: Vec::new(),
		})
	}
}
