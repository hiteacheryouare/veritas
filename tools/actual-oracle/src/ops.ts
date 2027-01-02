import { primeIds, takeUnusedPrimedIds } from './environment.ts';
import type { ActualSession } from './environment.ts';

export interface Op {
	op: string;
	[field: string]: any;
}

export type TransactionRef = string | { transferOf: string };

type OpHandler = (session: ActualSession, op: Op) => Promise<unknown>;

// Actual's own budget handlers, called with exactly the arguments its client
// sends (desktop-client/src/budget/mutations.ts:780-900). Unlike the api.*
// wrappers they skip the API's month and amount validation.
// Some of Actual's work outlives the call that started it: the 6- and
// 12-month averages start one `void setNMonthAvg` per category
// (budget/actions.ts:311-357), and the sheet recomputes on a later tick after
// a transaction changes. A person's next click always comes after that work,
// so `replay` lets it finish before the next op. `apply` and `generate` don't,
// which keeps the committed fixtures byte-identical.
const settle = () => new Promise(resolve => setTimeout(resolve, 0));

const BUDGET_ACTIONS = new Set([
	'budget-amount',
	'copy-previous-month',
	'copy-single-month',
	'set-zero',
	'set-3month-avg',
	'set-6month-avg',
	'set-12month-avg',
	'set-n-month-avg',
	'hold-for-next-month',
	'reset-hold',
	'cover-overspending',
	'transfer-available',
	'cover-overbudgeted',
	'transfer-category',
	'copy-until-year-end',
	'set-carryover',
	'reset-income-carryover'
]);

const required = (op: Op, ...fields: string[]) => {
	const missing = fields.filter(field => op[field] === undefined);
	if (missing.length > 0) {
		throw new Error(`missing field(s): ${missing.join(', ')}`);
	}
};

const createWithId = async (session: ActualSession, table: string, id: string, create: () => Promise<unknown>) => {
	// Actual's insert is a stream of column writes, and a write to an existing row
	// becomes an UPDATE, so a reused id would silently overwrite that row.
	if (await session.internal.db.first(`SELECT id FROM ${table} WHERE id = ?`, [id])) {
		throw new Error(`A ${table} row with id ${id} already exists`);
	}
	takeUnusedPrimedIds();
	primeIds(id);
	await create();
	const unused = takeUnusedPrimedIds();
	if (unused.length > 0) {
		throw new Error(`Actual never asked for an id, so ${id} was not used`);
	}
	const row = await session.internal.db.first(`SELECT id FROM ${table} WHERE id = ?`, [id]);
	if (!row) {
		throw new Error(`Actual allocated the supplied id ${id} to something other than a ${table} row`);
	}
};

const resolveTransaction = async ({ internal }: ActualSession, ref: TransactionRef): Promise<string> => {
	if (typeof ref === 'string') {
		return ref;
	}
	const row = await internal.db.first('SELECT transferred_id FROM transactions WHERE id = ?', [ref.transferOf]);
	if (!row?.transferred_id) {
		throw new Error(`Transaction ${ref.transferOf} has no transfer counterpart`);
	}
	return row.transferred_id;
};

const transferPayeeOf = async ({ internal }: ActualSession, account: string): Promise<string> => {
	const row = await internal.db.first('SELECT id FROM payees WHERE transfer_acct = ? AND tombstone = 0', [account]);
	if (!row) {
		throw new Error(`Account ${account} has no transfer payee`);
	}
	return row.id;
};

const resolvePayeeRefs = async (session: ActualSession, transaction: any): Promise<any> => {
	const resolved = { ...transaction };
	if (resolved.payee?.transferTo) {
		resolved.payee = await transferPayeeOf(session, resolved.payee.transferTo);
	}
	if (resolved.subtransactions) {
		resolved.subtransactions = await Promise.all(
			resolved.subtransactions.map((child: any) => resolvePayeeRefs(session, child))
		);
	}
	return resolved;
};

// Actual rebuilds the budget sheet for a new budget type without awaiting it.
// Recreating the budgets waits for that rebuild, and reopening the file leaves
// the sheet exactly as a fresh open would.
const reloadBudget = async (api: any, internal: any) => {
	await internal.send('get-budget-bounds');
	const [{ id }] = await api.getBudgets();
	await internal.send('close-budget');
	await api.loadBudget(id);
};

export const opHandlers: Record<string, OpHandler> = {
	createAccount: (session, op) => {
		required(op, 'id', 'name');
		return createWithId(session, 'accounts', op.id, () =>
			session.api.createAccount(
				{ name: op.name, offbudget: Boolean(op.offBudget), closed: Boolean(op.closed) },
				op.initialBalance
			)
		);
	},
	updateAccount: ({ api }, op) => {
		required(op, 'id', 'fields');
		return api.updateAccount(op.id, op.fields);
	},
	closeAccount: ({ api }, op) => {
		required(op, 'id');
		return api.closeAccount(op.id, op.transferAccount, op.transferCategory);
	},
	reopenAccount: ({ api }, op) => {
		required(op, 'id');
		return api.reopenAccount(op.id);
	},
	createAccountGroup: (session, op) => {
		required(op, 'id', 'name');
		return createWithId(session, 'account_groups', op.id, () => session.api.createAccountGroup({ name: op.name }));
	},

	createCategoryGroup: (session, op) => {
		required(op, 'id', 'name');
		return createWithId(session, 'category_groups', op.id, () =>
			session.api.createCategoryGroup({ name: op.name, hidden: Boolean(op.hidden) })
		);
	},
	updateCategoryGroup: ({ api }, op) => {
		required(op, 'id', 'fields');
		return api.updateCategoryGroup(op.id, op.fields);
	},
	createCategory: (session, op) => {
		required(op, 'id', 'name', 'group');
		return createWithId(session, 'categories', op.id, () =>
			session.api.createCategory({
				name: op.name,
				group_id: op.group,
				is_income: Boolean(op.isIncome),
				hidden: Boolean(op.hidden)
			})
		);
	},
	updateCategory: ({ api }, op) => {
		required(op, 'id', 'fields');
		return api.updateCategory(op.id, op.fields);
	},
	deleteCategory: ({ api }, op) => {
		required(op, 'id');
		return api.deleteCategory(op.id, op.transferCategory);
	},

	createPayee: (session, op) => {
		required(op, 'id', 'name');
		return createWithId(session, 'payees', op.id, () => session.api.createPayee({ name: op.name }));
	},
	mergePayees: ({ api }, op) => {
		required(op, 'target', 'merge');
		return api.mergePayees(op.target, op.merge);
	},
	deletePayee: ({ api }, op) => {
		required(op, 'id');
		return api.deletePayee(op.id);
	},
	createPayeeLocation: (session, op) => {
		required(op, 'id', 'payee', 'latitude', 'longitude');
		return createWithId(session, 'payee_locations', op.id, () =>
			session.internal.send('api/payee-location-create', {
				payeeId: op.payee,
				latitude: op.latitude,
				longitude: op.longitude
			})
		);
	},

	addTransactions: async (session, op) => {
		required(op, 'account', 'transactions');
		const transactions = await Promise.all(op.transactions.map((t: any) => resolvePayeeRefs(session, t)));
		return session.api.addTransactions(op.account, transactions, {
			runTransfers: op.runTransfers ?? true,
			learnCategories: op.learnCategories ?? false
		});
	},
	updateTransaction: async (session, op) => {
		required(op, 'id', 'fields');
		const fields = await resolvePayeeRefs(session, op.fields);
		return session.api.updateTransaction(await resolveTransaction(session, op.id), fields);
	},
	deleteTransaction: async (session, op) => {
		required(op, 'id');
		return session.api.deleteTransaction(await resolveTransaction(session, op.id));
	},

	setBudgetAmount: ({ api }, op) => {
		required(op, 'month', 'category', 'amount');
		return api.setBudgetAmount(op.month, op.category, op.amount);
	},
	setCarryover: ({ api }, op) => {
		required(op, 'month', 'category', 'flag');
		return api.setBudgetCarryover(op.month, op.category, op.flag);
	},
	holdForNextMonth: ({ api }, op) => {
		required(op, 'month', 'amount');
		return api.holdBudgetForNextMonth(op.month, op.amount);
	},
	resetHold: ({ api }, op) => {
		required(op, 'month');
		return api.resetBudgetHold(op.month);
	},
	transferAvailable: ({ internal }, op) => {
		required(op, 'month', 'amount', 'category');
		return internal.send('budget/transfer-available', { month: op.month, amount: op.amount, category: op.category });
	},
	moveBudget: ({ internal }, op) => {
		required(op, 'month', 'from', 'to', 'amount');
		return internal.send('budget/transfer-category', {
			month: op.month,
			amount: op.amount,
			from: op.from,
			to: op.to,
			currencyCode: op.currencyCode ?? ''
		});
	},
	coverOverspending: ({ internal }, op) => {
		required(op, 'month', 'from', 'to');
		return internal.send('budget/cover-overspending', {
			month: op.month,
			from: op.from,
			to: op.to,
			amount: op.amount,
			currencyCode: op.currencyCode ?? ''
		});
	},
	budgetAction: ({ internal }, op) => {
		required(op, 'action', 'args');
		if (!BUDGET_ACTIONS.has(op.action)) {
			throw new Error(`"${op.action}" isn't a budget action this op runs. Known: ${[...BUDGET_ACTIONS].join(', ')}`);
		}
		return internal.send(`budget/${op.action}`, op.args);
	},
	applyTemplates: ({ internal }, op) => {
		required(op, 'month');
		return internal.send('budget/apply-goal-template', { month: op.month });
	},
	storeNoteCleanups: ({ internal }) => internal.send('budget/store-note-cleanups'),

	createRule: ({ api }, op) => {
		required(op, 'id', 'conditions', 'actions');
		return api.createRule({
			id: op.id,
			stage: op.stage ?? null,
			conditionsOp: op.conditionsOp ?? 'and',
			conditions: op.conditions,
			actions: op.actions
		});
	},
	updateRule: ({ api }, op) => {
		required(op, 'id', 'conditions', 'actions');
		return api.updateRule({
			id: op.id,
			stage: op.stage ?? null,
			conditionsOp: op.conditionsOp ?? 'and',
			conditions: op.conditions,
			actions: op.actions
		});
	},
	deleteRule: async ({ api }, op) => {
		required(op, 'id');
		if (!(await api.deleteRule(op.id))) {
			throw new Error(`Actual refused to delete rule ${op.id}`);
		}
	},
	// The rule editor's Apply (dc/components/rules/RuleEditor.tsx:1259-1280): rows
	// from q('transactions').select('*'), and the rule's actions as `rule-get`
	// serializes them.
	applyActions: async ({ api, internal }, op) => {
		required(op, 'rule', 'transactions');
		const rule = await internal.send('rule-get', { id: op.rule });
		if (!rule) {
			throw new Error(`Rule ${op.rule} isn't loaded`);
		}
		const { data } = (await api.aqlQuery(
			api.q('transactions').filter({ id: { $oneof: op.transactions } }).select('*')
		)) as { data: unknown[] };
		const result = await internal.send('rule-apply-actions', { transactions: data, actions: rule.actions });
		if (!result) {
			throw new Error(`Actual couldn't parse the actions of rule ${op.rule}`);
		}
	},
	createSchedule: async (session, op) => {
		required(op, 'id', 'name', 'date');
		const { payee } = await resolvePayeeRefs(session, { payee: op.payee });
		return createWithId(session, 'schedules', op.id, () =>
			session.api.createSchedule({
				name: op.name,
				posts_transaction: Boolean(op.postsTransaction),
				payee: payee ?? null,
				account: op.account ?? null,
				amount: op.amount,
				amountOp: op.amountOp ?? 'is',
				date: op.date
			})
		);
	},
	runSchedules: ({ internal }) => internal.send('schedule/force-run-service'),
	// The schedule list's Skip, Post transaction (today) and Complete or Restart
	// menu items (dc/components/schedules/index.tsx:48-75).
	skipSchedule: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('schedule/skip-next-date', { id: op.id });
	},
	postSchedule: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('schedule/post-transaction', { id: op.id, today: Boolean(op.today) });
	},
	updateSchedule: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('schedule/update', {
			schedule: { id: op.id, ...op.fields },
			conditions: op.conditions,
			resetNextDate: op.resetNextDate
		});
	},
	// A person's next click comes later: the fixed clock only moves 1 ms per
	// 1,000 reads, and setNextDate tells a reset from a local write by timestamp.
	tick: async () => {
		for (let read = 0; read < 1000; read += 1) {
			Date.now();
		}
	},
	// What the 'sync' listener does when a budget opens (schedules/app.ts:858-881),
	// awaited here instead of left running: once a day, gated by lastScheduleRun.
	openBudgetSchedules: async ({ internal, today }) => {
		const prefs = await internal.send('load-prefs');
		if (prefs?.lastScheduleRun !== today) {
			await internal.send('schedule/force-run-service');
			await internal.send('save-prefs', { lastScheduleRun: today });
		}
	},

	setNote: ({ api }, op) => {
		required(op, 'id', 'note');
		return api.updateNote(op.id, op.note);
	},
	createTag: (session, op) => {
		required(op, 'id', 'tag');
		return createWithId(session, 'tags', op.id, () =>
			session.api.createTag({ tag: op.tag, color: op.color ?? null, description: op.description ?? null })
		);
	},
	updateTag: ({ api }, op) => {
		required(op, 'id', 'fields');
		return api.updateTag(op.id, op.fields);
	},
	deleteTag: ({ api }, op) => {
		required(op, 'id');
		return api.deleteTag(op.id);
	},
	// createTag for a name whose row exists, deleted or not: Actual updates that row
	// (tags/app.ts createTag) instead of inserting one, so no id is supplied.
	recreateTag: async ({ api, internal }, op) => {
		required(op, 'tag');
		if (!(await internal.db.first('SELECT id FROM tags WHERE tag = ?', [op.tag]))) {
			throw new Error(`No tags row named ${op.tag} to bring back`);
		}
		await api.createTag({ tag: op.tag, color: op.color ?? null, description: op.description ?? null });
	},
	// The tag page's own handlers. Tags are named, since Actual makes the ids of the ones it discovers.
	renameTag: async ({ internal }, op) => {
		required(op, 'tag', 'name');
		const row = await internal.db.first('SELECT id FROM tags WHERE tag = ? AND tombstone = 0', [op.tag]);
		if (!row) throw new Error(`No tag named ${op.tag} to rename`);
		await internal.send('tags-rename', { id: row.id, tag: op.name });
	},
	discoverTags: ({ internal }) => internal.send('tags-discover'),
	createCustomReport: (session, op) => {
		required(op, 'id');
		// reportText keeps the key order of nested JSON such as conditions.
		const report = op.reportText !== undefined ? JSON.parse(op.reportText) : op.report;
		return createWithId(session, 'custom_reports', op.id, () => session.internal.send('report/create', report));
	},
	// The report editor's save: the stored entity with the edited fields over it.
	updateCustomReport: async ({ internal }, op) => {
		required(op, 'id', 'setText');
		const reports = await internal.send('report/get');
		const report = reports.find((item: any) => item.id === op.id);
		if (!report) {
			throw new Error(`No custom report ${op.id}`);
		}
		const conditions = [...(report.conditions ?? []), ...JSON.parse(op.appendConditionsText ?? '[]')];
		await internal.send('report/update', { ...report, conditions, ...JSON.parse(op.setText) });
	},
	// A card's settings save: its stored meta with the changed keys over it.
	updateWidgetMeta: async ({ internal }, op) => {
		required(op, 'id', 'setText');
		const row = await internal.db.first('SELECT meta FROM dashboard WHERE id = ?', [op.id]);
		if (!row) {
			throw new Error(`No widget ${op.id}`);
		}
		const meta = row.meta ? JSON.parse(row.meta) : {};
		if (op.appendConditionsText !== undefined) {
			meta.conditions = [...(meta.conditions ?? []), ...JSON.parse(op.appendConditionsText)];
		}
		await internal.send('dashboard-update-widget', { id: op.id, meta: { ...meta, ...JSON.parse(op.setText) } });
	},
	moveWidget: ({ internal }, op) => {
		required(op, 'id', 'x', 'y', 'width', 'height');
		return internal.send('dashboard-update-widget', {
			id: op.id,
			x: op.x,
			y: op.y,
			width: op.width,
			height: op.height
		});
	},
	removeWidget: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('dashboard-remove-widget', op.id);
	},
	renameDashboardPage: ({ internal }, op) => {
		required(op, 'id', 'name');
		return internal.send('dashboard-rename', { id: op.id, name: op.name });
	},
	deleteDashboardPage: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('dashboard-delete', op.id);
	},
	moveDashboardPage: ({ internal }, op) => {
		required(op, 'id');
		return internal.send('dashboard-move', { id: op.id, targetId: op.targetId ?? null });
	},
	createDashboardPage: (session, op) => {
		required(op, 'id', 'name');
		return createWithId(session, 'dashboard_pages', op.id, () =>
			session.internal.send('dashboard-create', { name: op.name })
		);
	},
	addDashboardWidget: async ({ internal }, op) => {
		required(op, 'id', 'page', 'type', 'width', 'height');
		const { op: _op, page, ...widget } = op;
		const meta = op.metaText !== undefined ? JSON.parse(op.metaText) : (op.meta ?? null);
		const { metaText: _metaText, ...fields } = widget;
		await internal.send('dashboard-add-widget', { ...fields, meta, dashboard_page_id: page });
		if (!(await internal.db.first('SELECT id FROM dashboard WHERE id = ?', [op.id]))) {
			throw new Error(`Actual did not keep the supplied widget id ${op.id}`);
		}
	},
	createFilter: (session, op) => {
		required(op, 'id', 'name', 'conditions');
		return createWithId(session, 'transaction_filters', op.id, () =>
			session.internal.send('filter-create', {
				state: { name: op.name, conditions: op.conditions, conditionsOp: op.conditionsOp ?? 'and' },
				filters: []
			})
		);
	},
	setPreference: async ({ api, internal }, op) => {
		required(op, 'id', 'value');
		await api.setPreference(op.id, op.value);
		if (op.id === 'budgetType') {
			await reloadBudget(api, internal);
		}
	}
};

export const parseOpFile = (text: string): Op[] => {
	const parsed = JSON.parse(text);
	if (parsed?.version !== 1 || !Array.isArray(parsed.ops)) {
		throw new Error('An op file must look like {"version": 1, "ops": [...]}');
	}
	return parsed.ops;
};

export const applyOps = async (session: ActualSession, ops: Op[], { settleEachOp = false } = {}) => {
	for (const [index, op] of ops.entries()) {
		const handler = opHandlers[op.op];
		if (!handler) {
			throw new Error(`Op #${index} has unknown type "${op.op}"`);
		}
		try {
			await handler(session, op);
			if (settleEachOp) {
				await settle();
				// Actual 26.12's desktop asks for the budget bounds again after
				// every change to budget amounts, transactions, categories or
				// preferences (desktop-client/src/sync-events.ts:21-31,134-141).
				// Asking after every op is the same, because only those tables
				// can move the bounds.
				await session.internal.send('get-budget-bounds');
			}
		} catch (error) {
			throw new Error(`Op #${index} (${op.op}) failed: ${(error as Error).message}`, { cause: error });
		}
	}
};
