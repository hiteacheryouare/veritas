use veritas_domain::{
	Account, AccountId, AccountMeta, AccountMetaRow, AccountRate, BudgetData, Category,
	CategoryGroup, CategoryGroupId, CategoryId, CategoryKind, CategoryMapping, CategoryMeta,
	CategoryMetaRow, CivilDate, CoreError, Money, NewAccount, NewAccountKind, Payee, PayeeId,
	PayeeMapping, Row, SplitRole, Transaction, TransactionId, ValuationCadence, Widget, WidgetId,
	tax_bucket_name,
};

use crate::starter::StarterGroup;
use veritas_store::new_id;

/// The db of a brand-new Actual budget, made by `cargo xtask template`.
pub const TEMPLATE_DB: &[u8] = include_bytes!("../template/actual-26.12.0.sqlite");

/// Actual's gap between neighbouring `sort_order` values (db/sort.ts).
const SORT_INCREMENT: f64 = 16384.0;

fn invalid(message: impl Into<String>) -> CoreError {
	CoreError::Invalid(message.into())
}

/// The rows that turn a budget's categories into `groups`, in order: seed
/// rows are renamed, moved and re-sorted with plain updates, and every other
/// group and category is inserted with its identity mapping, as Actual's own
/// create does. Each category also gets its kind and tax bucket.
pub fn plan_starter_categories(
	data: &BudgetData,
	groups: &[StarterGroup],
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	let mut category_index = 0.0;
	for (group_index, starter) in groups.iter().enumerate() {
		let sort_order = (group_index as f64 + 1.0) * SORT_INCREMENT;
		let group_id = match &starter.seed {
			Some(seed) => {
				let existing = data
					.category_groups
					.get(seed)
					.ok_or_else(|| invalid(format!("the template has no group {seed}")))?;
				if existing.is_income != starter.is_income {
					return Err(invalid(format!(
						"the template's group {seed} can't change between income and expense"
					)));
				}
				rows.push(Row::CategoryGroup(CategoryGroup {
					name: starter.name.clone(),
					sort_order,
					..existing.clone()
				}));
				seed.clone()
			}
			None => {
				let id = CategoryGroupId::new(new_id());
				rows.push(Row::CategoryGroup(CategoryGroup {
					id: id.clone(),
					name: starter.name.clone(),
					is_income: starter.is_income,
					hidden: false,
					sort_order,
					tombstone: false,
				}));
				id
			}
		};
		for category in &starter.categories {
			if (category.kind == CategoryKind::Income) != starter.is_income {
				return Err(invalid(format!(
					"{} must be an income category exactly when its group is the income group",
					category.name
				)));
			}
			if let Some(bucket) = &category.tax_bucket
				&& tax_bucket_name(bucket).is_none()
			{
				return Err(invalid(format!("{bucket} isn't a tax bucket")));
			}
			category_index += 1.0;
			let sort_order = category_index * SORT_INCREMENT;
			let id = match &category.seed {
				Some(seed) => {
					let existing = data
						.categories
						.get(seed)
						.ok_or_else(|| invalid(format!("the template has no category {seed}")))?;
					rows.push(Row::Category(Category {
						name: category.name.clone(),
						group: group_id.clone(),
						is_income: starter.is_income,
						sort_order,
						..existing.clone()
					}));
					seed.clone()
				}
				None => {
					let id = CategoryId::new(new_id());
					rows.push(Row::Category(Category {
						id: id.clone(),
						name: category.name.clone(),
						group: group_id.clone(),
						is_income: starter.is_income,
						hidden: false,
						sort_order,
						tombstone: false,
					}));
					rows.push(Row::CategoryMapping(CategoryMapping {
						from: id.clone(),
						to: id.clone(),
					}));
					id
				}
			};
			rows.push(Row::CategoryMeta(CategoryMetaRow {
				category: id,
				meta: CategoryMeta {
					kind: Some(category.kind),
					tax_bucket: category.tax_bucket.clone(),
					archived_on: None,
				},
			}));
		}
	}
	Ok(rows)
}

/// D56: off-budget accounts for a 401(k) and an HSA, when setup's boxes are
/// checked, so gross-paycheck contributions classify as savings.
pub fn paycheck_accounts(retirement_401k: bool, hsa: bool) -> Vec<NewAccount> {
	let mut accounts = Vec::new();
	if retirement_401k {
		accounts.push(NewAccount {
			name: "401(k)".to_owned(),
			kind: NewAccountKind::Retirement,
			starting_balance: Money::ZERO,
			loan: None,
		});
	}
	if hsa {
		accounts.push(NewAccount {
			name: "HSA".to_owned(),
			kind: NewAccountKind::Investment,
			starting_balance: Money::ZERO,
			loan: None,
		});
	}
	accounts
}

/// `getStartingBalancePayee`: the income category named "Starting Balances",
/// else the first live income category.
fn starting_balance_category(data: &BudgetData) -> Option<CategoryId> {
	let live_income = || {
		data.categories
			.values()
			.filter(|c| c.is_income && !c.tombstone)
	};
	live_income()
		.find(|c| c.name.to_lowercase() == "starting balances")
		.or_else(|| live_income().next())
		.map(|c| c.id.clone())
}

/// The rows Actual's `createAccount` writes, plus the account's kind in
/// `veritas_account_meta`: the account, its transfer payee and mapping, and
/// for a non-zero balance a starting-balance transaction
/// dated `today` with the "Starting Balance" payee, created if needed.
pub fn plan_new_account(
	data: &BudgetData,
	account: &NewAccount,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	if account.name.trim().is_empty() {
		return Err(invalid("An account needs a name."));
	}
	let last = data
		.accounts
		.values()
		.filter(|a| a.off_budget == account.kind.off_budget())
		.map(|a| a.sort_order)
		.fold(0.0, f64::max);
	let id = AccountId::new(new_id());
	let transfer_payee = PayeeId::new(new_id());
	let mut rows = vec![
		Row::Account(Account {
			last_reconciled: None,
			id: id.clone(),
			name: account.name.clone(),
			off_budget: account.kind.off_budget(),
			closed: false,
			group: None,
			sort_order: last + SORT_INCREMENT,
			tombstone: false,
		}),
		Row::Payee(Payee {
			id: transfer_payee.clone(),
			name: String::new(),
			transfer_account: Some(id.clone()),
			favorite: false,
			learn_categories: true,
			tombstone: false,
		}),
		Row::PayeeMapping(PayeeMapping {
			from: transfer_payee.clone(),
			to: transfer_payee,
		}),
		Row::AccountMeta(AccountMetaRow {
			account: id.clone(),
			meta: {
				let terms = account.loan.clone().unwrap_or_default();
				AccountMeta {
					kind: Some(account.kind.account_kind()),
					loan_payment: terms.payment,
					loan_payment_day: terms.payment_day,
					lender: terms.lender,
					label: Some(account.kind.label().code().to_owned()),
					valuation_cadence: ValuationCadence::for_label(account.kind.label()),
				}
			},
		}),
	];
	if let Some(rate_e8) = account.loan.as_ref().and_then(|terms| terms.rate_e8) {
		let rate = AccountRate::first(id.clone(), rate_e8);
		rows.push(Row::AccountRate(rate.into()));
	}
	let opening = account.opening_balance()?;
	if opening != Money::ZERO {
		let existing = data
			.payees
			.values()
			.find(|p| !p.tombstone && p.name.to_lowercase() == "starting balance")
			.map(|p| p.id.clone());
		let payee = match existing {
			Some(payee) => payee,
			None => {
				let payee = PayeeId::new(new_id());
				rows.push(Row::Payee(Payee {
					id: payee.clone(),
					name: "Starting Balance".to_owned(),
					transfer_account: None,
					favorite: false,
					learn_categories: true,
					tombstone: false,
				}));
				rows.push(Row::PayeeMapping(PayeeMapping {
					from: payee.clone(),
					to: payee.clone(),
				}));
				payee
			}
		};
		rows.push(Row::Transaction(Transaction {
			id: TransactionId::new(new_id()),
			account: id,
			date: today,
			amount: opening,
			payee: Some(payee),
			imported_payee: None,
			category: if account.kind.off_budget() {
				None
			} else {
				starting_balance_category(data)
			},
			notes: None,
			cleared: true,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: true,
			sort_order: now_ms,
			tombstone: false,
			split_error: None,
		}));
	}
	Ok(rows)
}

/// The cards a budget made in Veritas starts with. They
/// stand in for the 12 cards Actual's template seeds
/// (`lc/src/shared/dashboard.ts:3`). Fred's pick: no Actual card computes
/// Net Profit or Spending by envelope, so the flow and forecast cards keep
/// their own names (`docs/finance/statements.md` ST-10.11).
const DEFAULT_CARDS: [DefaultCard; 3] = [
	DefaultCard::new("net-worth-card", 0, DefaultMeta::NetWorthTrend),
	DefaultCard::new("sankey-card", 4, DefaultMeta::SpentFlow),
	DefaultCard::new("balance-forecast-card", 8, DefaultMeta::None),
];

/// One 4×3 card on the first row, at column `x`.
struct DefaultCard {
	kind: &'static str,
	x: i64,
	meta: DefaultMeta,
}

impl DefaultCard {
	const WIDTH: i64 = 4;
	const HEIGHT: i64 = 3;

	const fn new(kind: &'static str, x: i64, meta: DefaultMeta) -> Self {
		DefaultCard { kind, x, meta }
	}
}

#[derive(Clone, Copy)]
enum DefaultMeta {
	NetWorthTrend,
	SpentFlow,
	None,
}

impl DefaultMeta {
	/// A `sliding-window` keeps its 12-month length and moves with today
	/// (`calculateTimeRange`, `desktop-client/src/components/reports/reportRanges.ts:281`).
	fn text(self, today: CivilDate) -> Result<Option<String>, CoreError> {
		let end = today.year_month();
		let time_frame = serde_json::json!({
			"start": end.offset(-11)?.to_string(),
			"end": end.to_string(),
			"mode": "sliding-window",
		});
		let meta = match self {
			DefaultMeta::NetWorthTrend => serde_json::json!({
				"timeFrame": time_frame,
				"interval": "Monthly",
				"mode": "trend",
			}),
			DefaultMeta::SpentFlow => serde_json::json!({
				"timeFrame": time_frame,
				"mode": "spent",
			}),
			DefaultMeta::None => return Ok(None),
		};
		Ok(Some(meta.to_string()))
	}
}

/// Swaps the template's dashboard cards for `DEFAULT_CARDS` on its one live
/// page. Only a budget being created calls this, so no card the person made
/// is ever touched. The template's cards are tombstoned, not deleted: a
/// native budget exports by replaying onto the template, which still has
/// them.
pub fn plan_default_dashboard(data: &BudgetData, today: CivilDate) -> Result<Vec<Row>, CoreError> {
	let page = data
		.dashboard_pages
		.values()
		.filter(|page| !page.tombstone)
		.min_by(|a, b| a.sort_order.total_cmp(&b.sort_order))
		.ok_or_else(|| invalid("the template has no dashboard"))?
		.id
		.clone();
	let mut rows: Vec<Row> = data
		.widgets
		.values()
		.filter(|widget| !widget.tombstone)
		.map(|widget| {
			Row::Widget(Widget {
				tombstone: true,
				..widget.clone()
			})
		})
		.collect();
	for card in DEFAULT_CARDS {
		rows.push(Row::Widget(Widget {
			id: WidgetId::new(new_id()),
			kind: Some(card.kind.to_owned()),
			width: Some(DefaultCard::WIDTH),
			height: Some(DefaultCard::HEIGHT),
			x: Some(card.x),
			y: Some(0),
			meta: card.meta.text(today)?,
			page: Some(page.clone()),
			tombstone: false,
		}));
	}
	Ok(rows)
}
