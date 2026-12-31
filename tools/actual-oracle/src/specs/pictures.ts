import type { Op } from '../ops.ts';
import { createRng } from '../rng.ts';
import { INCOME_CATEGORY, INCOME_GROUP, day, daysInMonth, idsFor, monthsBetween } from './builders.ts';
import type { FixtureSpec } from './builders.ts';

// The household the website's pictures show. Every name and amount is invented.
// Only the website's picture suite reads it, so it can change whenever a picture needs it to.

const TODAY = '2026-12-14';
const FIRST_MONTH = '2025-01';
const LAST_MONTH = '2026-12';

const id = idsFor('pictures');

const accounts = {
	checking: id('account', 'checking'),
	savings: id('account', 'savings'),
	card: id('account', 'card'),
	travelCard: id('account', 'travel-card'),
	cash: id('account', 'cash'),
	brokerage: id('account', 'brokerage'),
	house: id('account', 'house'),
	mortgage: id('account', 'mortgage'),
	carLoan: id('account', 'car-loan'),
	oldSavings: id('account', 'old-savings')
};

const groups = {
	home: id('group', 'home'),
	everyday: id('group', 'everyday'),
	debt: id('group', 'debt'),
	goals: id('group', 'goals'),
	giving: id('group', 'giving')
};

const envelope = {
	propertyTax: id('category', 'property-tax'),
	electric: id('category', 'electric'),
	water: id('category', 'water'),
	internet: id('category', 'internet'),
	phone: id('category', 'phone'),
	homeRepairs: id('category', 'home-repairs'),
	groceries: id('category', 'groceries'),
	dining: id('category', 'dining'),
	gas: id('category', 'gas'),
	household: id('category', 'household'),
	medical: id('category', 'medical'),
	streaming: id('category', 'streaming'),
	gym: id('category', 'gym'),
	carInsurance: id('category', 'car-insurance'),
	fun: id('category', 'fun'),
	mortgageInterest: id('category', 'mortgage-interest'),
	carInterest: id('category', 'car-interest'),
	principal: id('category', 'principal'),
	investing: id('category', 'investing'),
	emergency: id('category', 'emergency'),
	japan: id('category', 'japan'),
	laptop: id('category', 'laptop'),
	tires: id('category', 'tires'),
	vet: id('category', 'vet'),
	gifts: id('category', 'gifts'),
	charity: id('category', 'charity'),
	interest: id('category', 'interest')
};

const payees = {
	studio: id('payee', 'studio'),
	schools: id('payee', 'schools'),
	lender: id('payee', 'lender'),
	autoLender: id('payee', 'auto-lender'),
	electric: id('payee', 'electric'),
	water: id('payee', 'water'),
	internet: id('payee', 'internet'),
	phone: id('payee', 'phone'),
	streaming: id('payee', 'streaming'),
	gym: id('payee', 'gym'),
	insurer: id('payee', 'insurer'),
	grocer: id('payee', 'grocer'),
	cafe: id('payee', 'cafe'),
	bakery: id('payee', 'bakery'),
	trattoria: id('payee', 'trattoria'),
	fuel: id('payee', 'fuel'),
	hardware: id('payee', 'hardware'),
	pharmacy: id('payee', 'pharmacy'),
	clinic: id('payee', 'clinic'),
	vet: id('payee', 'vet'),
	foodBank: id('payee', 'food-bank'),
	bank: id('payee', 'bank'),
	books: id('payee', 'books'),
	toys: id('payee', 'toys'),
	roofer: id('payee', 'roofer'),
	plumber: id('payee', 'plumber'),
	county: id('payee', 'county'),
	cinema: id('payee', 'cinema'),
	records: id('payee', 'records'),
	chimney: id('payee', 'chimney'),
	snow: id('payee', 'snow')
};

const MORTGAGE_START = 31_850_000;
const MORTGAGE_RATE = 0.06125 / 12;
const MORTGAGE_PI = Math.round((MORTGAGE_START * MORTGAGE_RATE) / (1 - (1 + MORTGAGE_RATE) ** -360));
const ESCROW = 51_200;
const CAR_START = 1_786_000;
const CAR_RATE = 0.069 / 12;
const CAR_PAYMENT = 41_200;
const SAVINGS_RATE = 0.039 / 12;
const STUDIO_PAY = 238_500;
const SCHOOL_PAY = 141_200;

const isPast = (date: string) => date <= TODAY;

const scheduleId = (name: string) => id('schedule', name);
// Links a payment to its schedule, so Bills and Automations count it as paid.
const paidBy = (name: string) => ({ schedule: scheduleId(name) });

const structure = (): Op[] => [
	{ op: 'createAccountGroup', id: id('account-group', 'cash'), name: 'Cash' },
	{ op: 'createAccountGroup', id: id('account-group', 'credit'), name: 'Credit' },
	{ op: 'createAccountGroup', id: id('account-group', 'savings'), name: 'Savings and investments' },
	{ op: 'createAccountGroup', id: id('account-group', 'property'), name: 'Home and car' },

	{ op: 'createAccount', id: accounts.checking, name: 'Checking' },
	{ op: 'createAccount', id: accounts.savings, name: 'Savings' },
	{ op: 'createAccount', id: accounts.card, name: 'Credit Card' },
	{ op: 'createAccount', id: accounts.travelCard, name: 'Travel Card' },
	{ op: 'createAccount', id: accounts.cash, name: 'Cash' },
	{ op: 'createAccount', id: accounts.brokerage, name: 'Brokerage', offBudget: true },
	{ op: 'createAccount', id: accounts.house, name: 'House', offBudget: true },
	{ op: 'createAccount', id: accounts.mortgage, name: 'Mortgage', offBudget: true },
	{ op: 'createAccount', id: accounts.carLoan, name: 'Car Loan', offBudget: true },
	{ op: 'createAccount', id: accounts.oldSavings, name: 'Old Savings' },
	...[
		[accounts.checking, 'cash'],
		[accounts.cash, 'cash'],
		[accounts.savings, 'savings'],
		[accounts.brokerage, 'savings'],
		[accounts.card, 'credit'],
		[accounts.travelCard, 'credit'],
		[accounts.house, 'property'],
		[accounts.mortgage, 'property'],
		[accounts.carLoan, 'property']
	].map(([account, group]): Op => ({ op: 'updateAccount', id: account, fields: { account_group_id: id('account-group', group) } })),

	{ op: 'createCategoryGroup', id: groups.home, name: 'Home' },
	{ op: 'createCategoryGroup', id: groups.everyday, name: 'Everyday' },
	{ op: 'createCategoryGroup', id: groups.debt, name: 'Loans' },
	{ op: 'createCategoryGroup', id: groups.goals, name: 'Goals' },
	{ op: 'createCategoryGroup', id: groups.giving, name: 'Giving' },
	...(
		[
			[envelope.propertyTax, 'Tax & Insurance', groups.home],
			[envelope.electric, 'Electric', groups.home],
			[envelope.water, 'Water', groups.home],
			[envelope.internet, 'Internet', groups.home],
			[envelope.phone, 'Phone', groups.home],
			[envelope.homeRepairs, 'Home Repairs', groups.home],
			[envelope.groceries, 'Groceries', groups.everyday],
			[envelope.dining, 'Dining Out', groups.everyday],
			[envelope.gas, 'Gas', groups.everyday],
			[envelope.household, 'Household', groups.everyday],
			[envelope.medical, 'Medical', groups.everyday],
			[envelope.streaming, 'Streaming', groups.everyday],
			[envelope.gym, 'Gym', groups.everyday],
			[envelope.carInsurance, 'Car Insurance', groups.everyday],
			[envelope.fun, 'Fun Money', groups.everyday],
			[envelope.mortgageInterest, 'Mortgage Interest', groups.debt],
			[envelope.carInterest, 'Car Loan Interest', groups.debt],
			[envelope.principal, 'Loan Principal', groups.debt],
			[envelope.investing, 'Investing', groups.goals],
			[envelope.emergency, 'Emergency Fund', groups.goals],
			[envelope.japan, 'Japan Trip', groups.goals],
			[envelope.laptop, 'New Laptop', groups.goals],
			[envelope.tires, 'Winter Tires', groups.goals],
			[envelope.vet, 'Vet Bill', groups.goals],
			[envelope.gifts, 'Gifts', groups.giving],
			[envelope.charity, 'Charity', groups.giving]
		] as const
	)
		// Actual puts each new envelope at the top of its group.
		.toReversed()
		.map(([category, name, group]): Op => ({ op: 'createCategory', id: category, name, group })),
	{ op: 'createCategory', id: envelope.interest, name: 'Interest', group: INCOME_GROUP, isIncome: true },

	...(
		[
			[payees.studio, 'Kiteknot Studio'],
			[payees.schools, 'Quillmere Schools'],
			[payees.lender, 'Gablewick Home Loans'],
			[payees.autoLender, 'Saltfinch Auto Finance'],
			[payees.electric, 'Voltacorn Electric'],
			[payees.water, 'City Water & Sewer'],
			[payees.internet, 'Thistlewire Internet'],
			[payees.phone, 'Cove Mobile'],
			[payees.streaming, 'Flicker Plus'],
			[payees.gym, 'Kelp Gym'],
			[payees.insurer, 'Kestrel Auto Insurance'],
			[payees.grocer, 'Mossbell Market'],
			[payees.cafe, 'Kettle Owl Cafe'],
			[payees.bakery, 'Puddlehen Bakery'],
			[payees.trattoria, 'Trattoria Lucca'],
			[payees.fuel, 'Pinecrest Fuel'],
			[payees.hardware, 'Nailfox Hardware'],
			[payees.pharmacy, 'Dewmint Pharmacy'],
			[payees.clinic, 'Sorrelgate Clinic'],
			[payees.vet, 'Willow Creek Vet'],
			[payees.foodBank, 'Ladlefern Food Bank'],
			[payees.bank, 'Saltfinch Bank'],
			[payees.books, 'Paper Lantern Books'],
			[payees.toys, 'Juniper Toy Co.'],
			[payees.roofer, 'Gablejay Roofs'],
			[payees.plumber, 'Pipewren Plumbing'],
			[payees.county, 'County Tax Office'],
			[payees.cinema, 'Velvet Moth Cinema'],
			[payees.records, 'Groove Street Records'],
			[payees.chimney, 'Hearthside Chimney'],
			[payees.snow, 'Kettle Creek Snow Removal']
		] as const
	).map(([payee, name]): Op => ({ op: 'createPayee', id: payee, name })),

	{ op: 'createTag', id: id('tag', 'medical'), tag: 'medical', color: '#3f8f6b', description: 'Doctor visits and prescriptions' },
	{ op: 'createTag', id: id('tag', 'japan'), tag: 'japan', color: '#c4553a', description: 'The trip next fall' }
];

const openingBalances = (): Op[] => [
	...(
		[
			[accounts.checking, 420_000, INCOME_CATEGORY],
			[accounts.savings, 840_000, INCOME_CATEGORY],
			[accounts.cash, 8_000, INCOME_CATEGORY],
			[accounts.oldSavings, 215_000, INCOME_CATEGORY],
			[accounts.brokerage, 2_430_000, undefined],
			[accounts.house, 40_500_000, undefined],
			[accounts.mortgage, -MORTGAGE_START, undefined],
			[accounts.carLoan, -CAR_START, undefined]
		] as const
	).map(([account, amount, category]): Op => ({
		op: 'addTransactions',
		account,
		transactions: [{ id: id('txn', `${account}-opening`), date: '2025-01-01', amount, payee_name: 'Starting Balance', ...(category ? { category } : {}) }]
	})),
	{
		op: 'addTransactions',
		account: accounts.oldSavings,
		transactions: [{ id: id('txn', 'old-savings-move'), date: '2025-02-10', amount: -215_000, payee: { transferTo: accounts.savings }, notes: 'Moving to the new account' }]
	},
	{ op: 'closeAccount', id: accounts.oldSavings }
];

const fridays = (): string[] => {
	const dates: string[] = [];
	for (let date = new Date(Date.UTC(2025, 0, 3)); date.toISOString().slice(0, 10) <= TODAY; date.setUTCDate(date.getUTCDate() + 14)) {
		dates.push(date.toISOString().slice(0, 10));
	}
	return dates;
};

const seasonalElectric = (month: string) => {
	const m = Number(month.slice(5));
	return [17_800, 16_400, 12_900, 9_700, 7_400, 10_800, 15_600, 16_900, 11_200, 8_100, 9_900, 14_700][m - 1];
};

interface Spend {
	category: string;
	amount: number;
}

const build = (): Op[] => {
	const rng = createRng(20261214);
	const months = monthsBetween(FIRST_MONTH, LAST_MONTH);
	const ops: Op[] = [...structure(), ...rules(), ...openingBalances()];
	const spent = new Map<string, Spend[]>();
	const income = new Map<string, number>();
	const note = (month: string, category: string, amount: number) => {
		spent.set(month, [...(spent.get(month) ?? []), { category, amount }]);
	};

	let mortgage = MORTGAGE_START;
	let carLoan = CAR_START;
	let savings = 840_000 + 215_000;

	for (const [index, month] of months.entries()) {
		const txn = (name: string) => id('txn', `${month}-${name}`);
		const checking: any[] = [];
		const card: any[] = [];
		const savingsRows: any[] = [];
		const out = (rows: any[], name: string, date: string, amount: number, payee: string, category: string, extra: object = {}) => {
			if (!isPast(date)) return;
			rows.push({ id: txn(name), date, amount: -amount, payee, category, ...extra });
			note(month, category, amount);
		};

		for (const date of [day(month, 15), day(month, daysInMonth(month))]) {
			if (isPast(date)) {
				checking.push({ id: txn(`studio-${date}`), date, amount: STUDIO_PAY, payee: payees.studio, category: INCOME_CATEGORY, ...paidBy('studio') });
				income.set(month, (income.get(month) ?? 0) + STUDIO_PAY);
			}
		}

		const mortgageInterest = Math.round(mortgage * MORTGAGE_RATE);
		const mortgagePrincipal = MORTGAGE_PI - mortgageInterest;
		if (isPast(day(month, 1))) {
			mortgage -= mortgagePrincipal;
			checking.push({
				id: txn('mortgage'),
				date: day(month, 1),
				amount: -(MORTGAGE_PI + ESCROW),
				payee: payees.lender,
				...paidBy('mortgage'),
				subtransactions: [
					{ id: txn('mortgage-principal'), amount: -mortgagePrincipal, payee: { transferTo: accounts.mortgage }, category: envelope.principal },
					{ id: txn('mortgage-interest'), amount: -mortgageInterest, category: envelope.mortgageInterest },
					{ id: txn('mortgage-escrow'), amount: -ESCROW, category: envelope.propertyTax }
				]
			});
			note(month, envelope.principal, mortgagePrincipal);
			note(month, envelope.mortgageInterest, mortgageInterest);
			note(month, envelope.propertyTax, ESCROW);
		}

		const carInterest = Math.round(carLoan * CAR_RATE);
		if (isPast(day(month, 12))) {
			carLoan -= CAR_PAYMENT - carInterest;
			checking.push({
				id: txn('car'),
				date: day(month, 12),
				amount: -CAR_PAYMENT,
				payee: payees.autoLender,
				...paidBy('car'),
				subtransactions: [
					{ id: txn('car-principal'), amount: -(CAR_PAYMENT - carInterest), payee: { transferTo: accounts.carLoan }, category: envelope.principal },
					{ id: txn('car-interest'), amount: -carInterest, category: envelope.carInterest }
				]
			});
			note(month, envelope.principal, CAR_PAYMENT - carInterest);
			note(month, envelope.carInterest, carInterest);
		}

		out(checking, 'internet', day(month, 3), 7_000, payees.internet, envelope.internet, paidBy('internet'));
		out(checking, 'electric', day(month, 8), seasonalElectric(month) + rng.int(-900, 900), payees.electric, envelope.electric, paidBy('electric'));
		if (month !== LAST_MONTH) out(checking, 'water', day(month, 10), 5_200 + rng.int(0, 1_900), payees.water, envelope.water, paidBy('water'));
		if (month !== LAST_MONTH) out(checking, 'phone', day(month, 14), 8_500, payees.phone, envelope.phone, paidBy('phone'));
		out(checking, 'food-bank', day(month, 15), 2_500, payees.foodBank, envelope.charity);
		if (month.endsWith('-03') || month.endsWith('-09')) out(checking, 'insurance', day(month, 5), 61_800, payees.insurer, envelope.carInsurance, paidBy('insurance'));

		if (isPast(day(month, 5))) {
			checking.push({ id: txn('invest'), date: day(month, 5), amount: -80_000, payee: { transferTo: accounts.brokerage }, category: envelope.investing, notes: 'Monthly investment' });
			note(month, envelope.investing, 80_000);
		}
		if (month < '2026-06') {
			if (isPast(day(month, 16))) {
				checking.push({ id: txn('to-savings'), date: day(month, 16), amount: -200_000, payee: { transferTo: accounts.savings } });
				savings += 200_000;
			}
		} else {
			for (let dayOfMonth = 1; dayOfMonth <= daysInMonth(month); dayOfMonth++) {
				const date = day(month, dayOfMonth);
				if (new Date(`${date}T00:00:00Z`).getUTCDay() === 1 && isPast(date)) {
					checking.push({ id: txn(`to-savings-${dayOfMonth}`), date, amount: -50_000, payee: { transferTo: accounts.savings }, notes: 'Weekly savings' });
					savings += 50_000;
				}
			}
		}
		if (month < '2026-06' && isPast(day(month, daysInMonth(month)))) {
			const interest = Math.round(savings * SAVINGS_RATE);
			savings += interest;
			savingsRows.push({ id: txn('savings-interest'), date: day(month, daysInMonth(month)), amount: interest, payee: payees.bank, category: envelope.interest });
			income.set(month, (income.get(month) ?? 0) + interest);
		}

		for (const [n, dayOfMonth] of [3, 10, 17, 24].entries()) {
			out(card, `groceries-${n}`, day(month, dayOfMonth), 9_500 + rng.int(0, 7_000), payees.grocer, envelope.groceries, {
				imported_payee: `MOSSBELL MKT #${412 + n}`
			});
		}
		for (let n = 0; n < rng.int(2, 5); n++) {
			out(card, `coffee-${n}`, day(month, 2 + n * 6), 425 + rng.int(0, 355), payees.cafe, envelope.dining);
		}
		out(card, 'bakery', day(month, 9), 1_200 + rng.int(0, 1_400), payees.bakery, envelope.dining);
		out(card, 'dinner', day(month, 13), 4_800 + rng.int(0, 4_800), payees.trattoria, envelope.dining);
		out(card, 'fuel-1', day(month, 6), 3_800 + rng.int(0, 1_800), payees.fuel, envelope.gas);
		out(card, 'fuel-2', day(month, 20), 3_800 + rng.int(0, 1_800), payees.fuel, envelope.gas);
		out(card, 'streaming', day(month, 22), 1_549, payees.streaming, envelope.streaming, paidBy('streaming'));
		out(card, 'movies', day(month, 19), 2_400 + rng.int(0, 3_600), payees.cinema, envelope.fun);
		if (rng.chance(0.5)) out(card, 'records', day(month, 26), 1_800 + rng.int(0, 4_200), payees.records, envelope.fun);
		if (month <= '2026-09') out(card, 'gym', day(month, 2), 4_500, payees.gym, envelope.gym, paidBy('gym'));
		if (rng.chance(0.6) && month !== LAST_MONTH) out(card, 'hardware', day(month, 11), 1_800 + rng.int(0, 6_700), payees.hardware, envelope.household);
		if (rng.chance(0.5)) out(card, 'pharmacy', day(month, 7), 1_200 + rng.int(0, 2_800), payees.pharmacy, envelope.medical, { notes: 'Prescription #medical' });
		if (month.endsWith('-11') || month.endsWith('-12')) {
			out(card, 'books', day(month, 4), 3_400 + rng.int(0, 2_600), payees.books, envelope.gifts);
			out(card, 'toys', day(month, 12), 5_200 + rng.int(0, 4_000), payees.toys, envelope.gifts);
		}

		if (month === '2025-07') out(checking, 'vet', '2025-07-18', 34_000, payees.vet, envelope.vet, { notes: 'Dental cleaning' });
		if (month === '2025-09') out(checking, 'roof', '2025-09-23', 385_000, payees.roofer, envelope.homeRepairs, { notes: 'Roof repair after the storm' });
		if (month === '2026-02') out(checking, 'water-heater', '2026-02-17', 142_000, payees.plumber, envelope.homeRepairs, { notes: 'New water heater', schedule: scheduleId('water-heater') });
		if (month === '2026-04') out(checking, 'checkup', '2026-04-02', 8_500, payees.clinic, envelope.medical, { notes: 'Checkup copay' });
		if (month === '2025-11') out(card, 'winter-gear', '2025-11-08', 21_400, payees.hardware, envelope.household, { notes: 'Snow shovel and salt' });
		if (month === LAST_MONTH) {
			out(card, 'holiday-dinner', '2026-12-12', 11_260, payees.trattoria, envelope.dining, { notes: 'Holiday dinner with the neighbors' });
			out(card, 'lights', '2026-12-05', 7_935, payees.hardware, envelope.household, { notes: 'Lights and extension cords' });
		}

		const cardPayment = cardTotal(ops, previousMonth(month));
		if (cardPayment > 0 && isPast(day(month, 25))) {
			checking.push({ id: txn('card-payment'), date: day(month, 25), amount: -cardPayment, payee: { transferTo: accounts.card }, notes: 'Paid in full' });
		}

		ops.push(
			{ op: 'addTransactions', account: accounts.checking, transactions: checking },
			{ op: 'addTransactions', account: accounts.card, transactions: card }
		);
		if (savingsRows.length) ops.push({ op: 'addTransactions', account: accounts.savings, transactions: savingsRows });
		if (month.endsWith('-03') || month.endsWith('-06') || month.endsWith('-09') || month.endsWith('-12')) {
			const date = day(month, 28);
			if (isPast(date)) {
				ops.push({
					op: 'addTransactions',
					account: accounts.brokerage,
					transactions: [{ id: txn('dividend'), date, amount: 9_800 + index * 210, payee_name: 'Dividend' }]
				});
			}
		}
	}

	for (const date of fridays()) {
		ops.push({
			op: 'addTransactions',
			account: accounts.checking,
			transactions: [{ id: id('txn', `schools-${date}`), date, amount: SCHOOL_PAY, payee: payees.schools, category: INCOME_CATEGORY, ...paidBy('schools') }]
		});
		const month = date.slice(0, 7);
		income.set(month, (income.get(month) ?? 0) + SCHOOL_PAY);
	}
	ops.push({
		op: 'addTransactions',
		account: accounts.checking,
		transactions: [{ id: id('txn', 'tax-refund'), date: '2025-03-14', amount: 118_000, payee_name: 'State Tax Refund', category: INCOME_CATEGORY }]
	});
	income.set('2025-03', (income.get('2025-03') ?? 0) + 118_000);

	ops.push({
		op: 'addTransactions',
		account: accounts.travelCard,
		transactions: [
			{ id: id('txn', 'travel-records'), date: '2026-11-21', amount: -2_740, payee: payees.records, category: envelope.fun },
			{ id: id('txn', 'travel-movies'), date: '2026-11-28', amount: -3_100, payee: payees.cinema, category: envelope.fun }
		]
	});

	ops.push(...budgeting(months, spent, income), ...schedules(), ...notes());
	return ops;
};

const previousMonth = (month: string) => {
	const [year, m] = month.split('-').map(Number);
	return m === 1 ? `${year - 1}-12` : `${year}-${String(m - 1).padStart(2, '0')}`;
};

const cardTotal = (ops: Op[], month: string) =>
	ops
		.filter((op: any) => op.op === 'addTransactions' && op.account === accounts.card)
		.flatMap((op: any) => op.transactions)
		.filter((t: any) => t.date.startsWith(month))
		.reduce((sum: number, t: any) => sum - t.amount, 0);

// What a careful household budgets. Everyday envelopes are topped up to their plan each month, and
// raised to cover a month that cost more; goals and yearly costs build up. The rest of each month's
// income goes to the Emergency Fund, after holding a month's costs for next month. December is mid-month: Dining Out is already over and Household is low.
const MONTH_AHEAD = 560_000;

const BUILDS_UP = new Set([envelope.propertyTax, envelope.homeRepairs, envelope.carInsurance, envelope.investing, envelope.japan, envelope.laptop, envelope.tires]);

const PLAN: [string, number][] = [
	[envelope.propertyTax, ESCROW],
	[envelope.electric, 14_000],
	[envelope.water, 6_500],
	[envelope.internet, 7_000],
	[envelope.phone, 8_500],
	[envelope.homeRepairs, 15_000],
	[envelope.groceries, 60_000],
	[envelope.dining, 22_000],
	[envelope.gas, 11_000],
	[envelope.household, 9_000],
	[envelope.medical, 4_000],
	[envelope.streaming, 1_600],
	[envelope.gym, 4_500],
	[envelope.carInsurance, 10_300],
	[envelope.fun, 15_000],
	[envelope.mortgageInterest, 164_000],
	[envelope.carInterest, 10_000],
	[envelope.principal, 70_000],
	[envelope.investing, 80_000],
	[envelope.japan, 40_000],
	[envelope.laptop, 15_000],
	[envelope.tires, 10_000],
	[envelope.gifts, 6_000],
	[envelope.charity, 2_500]
];

const budgeting = (months: string[], spent: Map<string, Spend[]>, income: Map<string, number>): Op[] => {
	const ops: Op[] = [];
	const available = new Map<string, number>();
	let toBudget = 420_000 + 840_000 + 8_000 + 215_000;
	for (const month of months) {
		const spending = new Map<string, number>();
		for (const { category, amount } of spent.get(month) ?? []) {
			spending.set(category, (spending.get(category) ?? 0) + amount);
		}
		toBudget += income.get(month) ?? 0;
		const december = month === LAST_MONTH;
		for (const [category, planned] of PLAN) {
			let amount = planned;
			if (category === envelope.gym && month > '2026-09') amount = 0;
			if (category === envelope.laptop && month < '2026-04') amount = 0;
			if (category === envelope.tires && (month < '2026-03' || month > '2026-11')) amount = 0;
			if (category === envelope.gifts && (month.endsWith('-11') || month.endsWith('-12'))) amount = 18_000;
			if (december && category === envelope.dining) amount = 15_000;
			const before = available.get(category) ?? 0;
			if (!BUILDS_UP.has(category)) amount = Math.max(0, Math.ceil((amount - before) / 1_000) * 1_000);
			const need = (spending.get(category) ?? 0) - before;
			if (need > amount && !(december && category === envelope.dining)) amount = Math.ceil(need / 1_000) * 1_000;
			available.set(category, before + amount - (spending.get(category) ?? 0));
			toBudget -= amount;
			if (amount) ops.push({ op: 'setBudgetAmount', month, category, amount });
		}
		if (month === '2025-01') {
			ops.push({ op: 'setBudgetAmount', month, category: envelope.vet, amount: 34_000 });
			toBudget -= 34_000;
		}
		const keep = december ? 38_640 : MONTH_AHEAD;
		const emergency = Math.max(0, toBudget - keep);
		if (emergency) ops.push({ op: 'setBudgetAmount', month, category: envelope.emergency, amount: emergency });
		toBudget -= emergency;
		if (!december && toBudget > 0) ops.push({ op: 'holdForNextMonth', month, amount: toBudget });
	}
	return ops;
};

const rules = (): Op[] => [
	{
		op: 'createRule',
		id: id('rule', 'greenleaf'),
		stage: 'pre',
		conditionsOp: 'and',
		conditions: [{ field: 'imported_payee', op: 'contains', value: 'MOSSBELL', type: 'imported_payee' }],
		actions: [
			{ field: 'payee', op: 'set', value: payees.grocer, type: 'id' },
			{ field: 'category', op: 'set', value: envelope.groceries, type: 'id' }
		]
	},
	{
		op: 'createRule',
		id: id('rule', 'coffee'),
		stage: null,
		conditionsOp: 'and',
		conditions: [{ field: 'payee', op: 'is', value: payees.cafe, type: 'id' }],
		actions: [{ field: 'category', op: 'set', value: envelope.dining, type: 'id' }]
	}
];

const monthly = (start: string, extra: object = {}) => ({
	start,
	frequency: 'monthly',
	interval: 1,
	patterns: [],
	skipWeekend: false,
	weekendSolveMode: 'after',
	endMode: 'never',
	...extra
});

const schedules = (): Op[] => [
	{ op: 'createSchedule', id: scheduleId('mortgage'), name: 'Mortgage', postsTransaction: false, payee: payees.lender, account: accounts.checking, amount: -(MORTGAGE_PI + ESCROW), amountOp: 'is', date: monthly('2025-01-01') },
	{ op: 'createSchedule', id: scheduleId('car'), name: 'Car Loan', postsTransaction: false, payee: payees.autoLender, account: accounts.checking, amount: -CAR_PAYMENT, amountOp: 'is', date: monthly('2025-01-12') },
	{ op: 'createSchedule', id: scheduleId('internet'), name: 'Internet', postsTransaction: true, payee: payees.internet, account: accounts.checking, amount: -7_000, amountOp: 'is', date: monthly('2025-01-03') },
	{ op: 'createSchedule', id: scheduleId('electric'), name: 'Electric', postsTransaction: false, payee: payees.electric, account: accounts.checking, amount: -14_000, amountOp: 'isapprox', date: monthly('2025-01-08') },
	{ op: 'createSchedule', id: scheduleId('water'), name: 'Water', postsTransaction: false, payee: payees.water, account: accounts.checking, amount: -6_000, amountOp: 'isapprox', date: monthly('2025-01-10') },
	{ op: 'createSchedule', id: scheduleId('phone'), name: 'Phone', postsTransaction: false, payee: payees.phone, account: accounts.checking, amount: -8_500, amountOp: 'is', date: monthly('2025-01-14') },
	{ op: 'createSchedule', id: scheduleId('streaming'), name: 'Flicker Plus', postsTransaction: true, payee: payees.streaming, account: accounts.card, amount: -1_549, amountOp: 'is', date: monthly('2025-01-22') },
	{ op: 'createSchedule', id: scheduleId('gym'), name: 'Gym', postsTransaction: false, payee: payees.gym, account: accounts.card, amount: -4_500, amountOp: 'is', date: monthly('2025-01-02') },
	{ op: 'createSchedule', id: scheduleId('insurance'), name: 'Car Insurance', postsTransaction: false, payee: payees.insurer, account: accounts.checking, amount: -61_800, amountOp: 'is', date: monthly('2025-03-05', { interval: 6 }) },
	{ op: 'createSchedule', id: scheduleId('studio'), name: 'Paycheck', postsTransaction: false, payee: payees.studio, account: accounts.checking, amount: STUDIO_PAY, amountOp: 'is', date: monthly('2025-01-15', { patterns: [{ type: 'day', value: 15 }, { type: 'day', value: -1 }] }) },
	{ op: 'createSchedule', id: scheduleId('schools'), name: 'School Paycheck', postsTransaction: false, payee: payees.schools, account: accounts.checking, amount: SCHOOL_PAY, amountOp: 'is', date: { start: '2025-01-03', frequency: 'weekly', interval: 2, patterns: [], skipWeekend: false, weekendSolveMode: 'after', endMode: 'never' } },
	{ op: 'createSchedule', id: scheduleId('chimney'), name: 'Chimney Inspection', postsTransaction: false, payee: payees.chimney, account: accounts.checking, amount: -6_200, amountOp: 'is', date: '2026-12-07' },
	{ op: 'createSchedule', id: scheduleId('snow'), name: 'Snow Removal', postsTransaction: false, payee: payees.snow, account: accounts.checking, amount: -9_000, amountOp: 'is', date: '2026-11-27' },
	{ op: 'createSchedule', id: scheduleId('weekly-savings'), name: 'Weekly Savings', postsTransaction: false, payee: { transferTo: accounts.savings }, account: accounts.checking, amount: -50_000, amountOp: 'is', date: { start: '2026-12-21', frequency: 'weekly', interval: 1, patterns: [], skipWeekend: false, weekendSolveMode: 'after', endMode: 'never' } },
	{ op: 'createSchedule', id: scheduleId('allowance'), name: 'Cash Allowance', postsTransaction: false, payee: { transferTo: accounts.cash }, account: accounts.checking, amount: -4_000, amountOp: 'is', date: monthly('2026-01-02') },
	{ op: 'createSchedule', id: scheduleId('water-heater'), name: 'Water Heater', postsTransaction: false, payee: payees.plumber, account: accounts.checking, amount: -142_000, amountOp: 'is', date: '2026-02-17' },
	{ op: 'createSchedule', id: scheduleId('tires'), name: 'New Tires', postsTransaction: false, payee: payees.hardware, account: accounts.card, amount: -64_000, amountOp: 'is', date: '2026-12-19' },
	{ op: 'createSchedule', id: scheduleId('refund'), name: 'Tax Refund', postsTransaction: false, account: accounts.checking, amount: 121_000, amountOp: 'is', date: '2027-03-12' }
];

const notes = (): Op[] => [
	{ op: 'setNote', id: envelope.japan, note: 'Two weeks in October 2027.' },
	{ op: 'setNote', id: `account-${accounts.checking}`, note: 'Joint account at Saltfinch Bank.' }
];

export const pictures: FixtureSpec = { budgetName: 'Our Budget', today: TODAY, build };
