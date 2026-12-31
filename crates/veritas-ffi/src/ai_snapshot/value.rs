use veritas_domain::Money;

use super::AiSnapshotAmounts;

pub(super) const FORMAT: &str = "veritas.snapshot";
pub(super) const VERSION: u32 = 1;

/// Everything a snapshot says, before any text is written. JSON and Markdown
/// are both written from this one value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Snapshot {
	pub budget_id: Option<String>,
	pub budget_name: Option<String>,
	pub as_of: String,
	pub as_of_date: String,
	pub currency: Option<String>,
	pub old_scale_notice: Option<String>,
	pub redaction: Redaction,
	pub accounts: Vec<Account>,
	pub totals: Totals,
	pub months: Vec<BudgetMonth>,
	pub goals: Vec<Goal>,
	pub missed_bills: Vec<Bill>,
	pub bills: Vec<Bill>,
	pub net_profit: Vec<NetProfitMonth>,
	pub transactions: Option<Transactions>,
	pub append_instructions: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct Redaction {
	pub hide_payees: bool,
	pub hide_notes: bool,
	pub amounts: AiSnapshotAmounts,
	/// SNAP-0.8.4: how many the user chose, never which.
	pub left_out_accounts: usize,
	pub left_out_categories: usize,
}

impl Redaction {
	pub(super) fn percent(&self) -> bool {
		self.amounts == AiSnapshotAmounts::Percent
	}

	pub(super) fn leaves_out(&self) -> bool {
		self.left_out_accounts + self.left_out_categories > 0
	}
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Totals {
	pub assets: Money,
	pub liabilities: Money,
	pub net_worth: Money,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Account {
	pub id: String,
	pub name: String,
	pub kind: &'static str,
	pub sentence: String,
	pub label: Option<&'static str>,
	pub balance: Money,
	pub closed: bool,
	pub deleted: bool,
	/// SNAP-1.3: the VAL-5.3 date, as `YYYY-MM-DD`.
	pub value_updated_on: Option<String>,
	/// `gift` or `transit` (WAL-7).
	pub card_kind: Option<&'static str>,
	/// SNAP-1: only for an account whose interest is kept track of.
	pub interest: Option<Interest>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Interest {
	/// A percentage, `4.40`, and `apr` or `apy`.
	pub rate: Option<(String, &'static str)>,
	/// `ask` or `auto`, for savings.
	pub posting: Option<&'static str>,
	/// For a loan: `false` while its interest is added to it.
	pub paying: Option<bool>,
	pub estimated_on: String,
	pub unpaid: Option<Money>,
	/// Each date with its estimate.
	pub waiting: Vec<(String, Money)>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct BudgetMonth {
	pub month: String,
	pub to_budget: Money,
	pub budget_income: Money,
	pub from_last_month: Money,
	pub overspent_last_month: Money,
	pub budgeted: Money,
	pub for_next_month: Money,
	pub activity: Money,
	pub available: Money,
	pub groups: Vec<EnvelopeGroup>,
}

/// An income group carries `received` and nothing else; an expense group
/// carries the other three.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct EnvelopeGroup {
	pub id: String,
	pub name: String,
	pub hidden: bool,
	pub is_income: bool,
	pub figures: Figures,
	pub envelopes: Vec<Envelope>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Envelope {
	pub id: String,
	pub name: String,
	pub hidden: bool,
	pub archived: bool,
	pub closed_goal: bool,
	pub kind: &'static str,
	pub rollover: bool,
	pub figures: Figures,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) enum Figures {
	Expense {
		budgeted: Money,
		activity: Money,
		available: Money,
	},
	Income {
		received: Money,
	},
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Goal {
	pub id: String,
	pub category_id: String,
	pub name: String,
	pub state: &'static str,
	pub target: Money,
	pub reached_month: Option<String>,
	pub closed_month: Option<String>,
	pub available: Option<Money>,
	pub target_date: Option<String>,
	pub progress_percent: Option<u8>,
	pub suggested_monthly: Option<Money>,
	pub months_left: Option<u32>,
	pub pace: Option<&'static str>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Bill {
	pub id: String,
	pub name: Option<String>,
	pub payee_id: Option<String>,
	pub payee: Option<String>,
	pub date: String,
	pub status: &'static str,
	pub missed_count: Option<u32>,
	pub amount: Option<Money>,
	pub amount_kind: Option<&'static str>,
	pub direction: &'static str,
	/// BL-7: `bill`, `paycheck` or `scheduled`.
	pub filed_as: &'static str,
	pub account_id: Option<String>,
	pub account: Option<String>,
	pub auto_post: bool,
	pub transfers_to: Option<Counterpart>,
}

/// The user's own account on the other side of a transfer. A left-out one
/// keeps only its type, and that only on a bill (SNAP-0.8.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Counterpart {
	pub id: String,
	pub name: String,
	pub kind: Option<&'static str>,
	pub left_out: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct NetProfitMonth {
	pub month: String,
	pub partial: bool,
	pub income: Money,
	pub expenses: Money,
	/// The part of `expenses` added to loans with no money moved.
	pub interest_added: Money,
	pub net_profit: Money,
	pub debt_paydown: Money,
	pub savings: Money,
	pub net_cash_flow: Money,
	pub unreviewed: Money,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Transactions {
	pub requested_from: String,
	pub effective_from: String,
	pub to: String,
	pub total_matching: usize,
	pub partial_day: Option<String>,
	pub rows: Vec<Row>,
}

impl Transactions {
	pub(super) fn is_cut(&self) -> bool {
		self.rows.len() < self.total_matching
	}
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Row {
	pub id: String,
	pub date: String,
	pub account_id: String,
	pub account: String,
	pub amount: Money,
	pub payee_id: Option<String>,
	pub payee: Option<String>,
	pub category_id: Option<String>,
	pub category: Option<String>,
	pub kind: Option<&'static str>,
	pub leg: Option<&'static str>,
	pub flags: Vec<&'static str>,
	pub notes: Option<String>,
	pub transfer_to: Option<Counterpart>,
	pub adjustment: Option<&'static str>,
	pub split_difference: Option<Money>,
	pub lines: Vec<Line>,
	/// SNAP-6.4: a row D88 derives from a valuation. It carries no payee and
	/// no notes.
	pub value_update: bool,
	/// Interest whose amount is still ours.
	pub estimate: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct Line {
	pub amount: Money,
	pub payee_id: Option<String>,
	pub payee: Option<String>,
	pub category_id: Option<String>,
	pub category: Option<String>,
	pub kind: Option<&'static str>,
	pub leg: Option<&'static str>,
	pub flags: Vec<&'static str>,
	pub notes: Option<String>,
	pub transfer_to: Option<Counterpart>,
	pub estimate: bool,
}
