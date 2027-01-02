export const paycheckCents = 320000;

export const balanceStates = [
	{ label: 'Too little assigned', assigned: 290000 },
	{ label: 'Adds up', assigned: paycheckCents },
	{ label: 'Too much assigned', assigned: 335000 },
];

export type Frequency = 12 | 6 | 4 | 2 | 1;
export interface Bill { label: string; amountCents: number; perYear: Frequency; dueInMonths: number; savedCents: number }

export const frequencies: { perYear: Frequency; label: string }[] = [
	{ perYear: 12, label: 'Every month' },
	{ perYear: 6, label: 'Every 2 months' },
	{ perYear: 4, label: 'Every quarter' },
	{ perYear: 2, label: 'Twice a year' },
	{ perYear: 1, label: 'Every year' },
];

export const bills: Bill[] = [
	{ label: 'Car insurance', amountCents: 72000, perYear: 2, dueInMonths: 4, savedCents: 0 },
	{ label: 'Car registration', amountCents: 10000, perYear: 1, dueInMonths: 12, savedCents: 0 },
];

export const dueWithinCycle = (b: Bill) => Math.min(Math.max(1, b.dueInMonths), 12 / b.perYear);

export const billMath = (b: Bill) => {
	const perYear = b.amountCents * b.perYear;
	const steady = Math.ceil(perYear / 12);
	const remaining = Math.max(0, b.amountCents - b.savedCents);
	return {
		perYear,
		steady,
		extra: steady * 12 - perYear,
		remaining,
		untilNext: remaining === 0 ? 0 : Math.ceil(remaining / dueWithinCycle(b)),
	};
};

export const sawtooth = { billCents: 72000, monthlyCents: 12000, dueMonths: [6, 12] };

export const unexpected = [
	{ label: 'Vehicle repair or replacement', percent: 30 },
	{ label: 'House or appliance repair', percent: 22 },
	{ label: 'Major medical', percent: 21 },
];

const sum = (values: number[]) => values.reduce((a, b) => a + b, 0);

export const emergencyExample = { monthlyCents: 261500, months: 3, savedCents: 120000, perMonthCents: 30000 };

export const emergencyPlan = (monthlyCents: number, months: number, savedCents: number, perMonthCents: number) => {
	const targetCents = monthlyCents * months;
	const missingCents = Math.max(0, targetCents - savedCents);
	const monthsToGo = missingCents === 0 ? 0 : perMonthCents > 0 ? Math.ceil(missingCents / perMonthCents) : null;
	return { targetCents, missingCents, monthsToGo };
};

export const monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

export const incomeExample = [215000, 240000, 310000, 365000, 430000, 520000, 485000, 410000, 330000, 290000, 230000, 265000];

export const incomeStats = (incomes: number[]) => ({
	lowest: Math.min(...incomes),
	average: Math.floor(sum(incomes) / incomes.length),
	total: sum(incomes),
});

export const holdingEnvelope = (incomes: number[], drawCents: number, startCents = 0) => {
	let balance = startCents;
	const months = incomes.map((income) => {
		balance += income - drawCents;
		return balance;
	});
	return { months, short: months.filter((b) => b < 0).length, lowest: Math.min(...months), end: balance };
};

export const stubExample = { grossCents: 240000, retirementPercent: 5, healthCents: 8500, lifeCents: 450, periods: 26, paycheckNumber: 3 };

const singleStandard2027 = [
	{ from: 0, baseCents: 0, rate: 0 },
	{ from: 800000, baseCents: 0, rate: 0.1 },
	{ from: 2080000, baseCents: 128000, rate: 0.12 },
	{ from: 6002500, baseCents: 598700, rate: 0.22 },
	{ from: 11712500, baseCents: 1854900, rate: 0.24 },
];

const tentative = (annualCents: number, table: typeof singleStandard2027) => {
	const row = table.findLast((r) => annualCents >= r.from)!;
	return row.baseCents + (annualCents - row.from) * row.rate;
};

export const payStub = (retirementPercent: number) => {
	const { grossCents, healthCents, lifeCents, periods } = stubExample;
	const retirementCents = Math.round((grossCents * retirementPercent) / 100);
	const incomeTaxWagesCents = grossCents - retirementCents - healthCents;
	const adjustedAnnualCents = Math.max(0, incomeTaxWagesCents * periods - 860000);
	const federalCents = Math.round(tentative(adjustedAnnualCents, singleStandard2027) / periods);
	const ficaWagesCents = grossCents - healthCents;
	const socialSecurityCents = Math.round(ficaWagesCents * 0.062);
	const medicareCents = Math.round(ficaWagesCents * 0.0145);
	const netCents = grossCents - retirementCents - healthCents - federalCents - socialSecurityCents - medicareCents - lifeCents;
	return { grossCents, retirementCents, healthCents, incomeTaxWagesCents, federalCents, ficaWagesCents, socialSecurityCents, medicareCents, lifeCents, netCents };
};

export const withholdingExample = { expectedTaxCents: 990400, withheldCents: 0, perPaycheckCents: 21477, paychecksLeft: 26 };

export const withholdingFix = (expectedTaxCents: number, withheldCents: number, perPaycheckCents: number, paychecksLeft: number) => {
	const projectedCents = withheldCents + perPaycheckCents * paychecksLeft;
	const gapCents = expectedTaxCents - projectedCents;
	const changeCents = paychecksLeft > 0 ? Math.ceil(Math.abs(gapCents) / paychecksLeft) * Math.sign(gapCents) : 0;
	return { projectedCents, gapCents, changeCents };
};

export interface CardEvent { day: number; cents: number; label: string }

export const cardExample = {
	aprPercent: 24,
	days: 31,
	startCents: 120000,
	paymentCents: 50000,
	paymentDay: 12,
	purchases: [
		{ day: 6, cents: 8400, label: 'Groceries' },
		{ day: 20, cents: 23000, label: 'Car repair' },
		{ day: 27, cents: 4600, label: 'Pharmacy' },
	] as CardEvent[],
};

export const cardCycle = (startCents: number, events: CardEvent[], days: number, aprPercent: number) => {
	let balance = startCents;
	const daily = Array.from({ length: days }, (_, i) => {
		for (const e of events) if (e.day === i + 1) balance += e.cents;
		return balance;
	});
	const totalCents = sum(daily.map((b) => Math.max(0, b)));
	return { daily, averageCents: totalCents / days, interestCents: Math.round((totalCents * aprPercent) / 100 / 365), endCents: balance };
};

export const cardEvents = (paymentDay: number, paymentCents = cardExample.paymentCents): CardEvent[] => [
	...cardExample.purchases,
	{ day: paymentDay, cents: -paymentCents, label: 'Payment' },
];

export interface Debt { label: string; balanceCents: number; aprPercent: number; minimumCents: number }
export type Method = 'rate' | 'balance';

export const debtExample: { debts: Debt[]; budgetCents: number } = {
	budgetCents: 50000,
	debts: [
		{ label: 'Card A', balanceCents: 600000, aprPercent: 24.99, minimumCents: 15000 },
		{ label: 'Card B', balanceCents: 250000, aprPercent: 18.99, minimumCents: 7500 },
		{ label: 'Personal loan', balanceCents: 120000, aprPercent: 11, minimumCents: 6000 },
	],
};

export const MONTH_LIMIT = 600;

export const payoff = (debts: Debt[], budgetCents: number, method: Method) => {
	const order = debts
		.map((d, i) => ({ ...d, i }))
		.toSorted((a, b) => (method === 'rate' ? b.aprPercent - a.aprPercent || a.balanceCents - b.balanceCents : a.balanceCents - b.balanceCents || b.aprPercent - a.aprPercent))
		.map((d) => d.i);
	const left = debts.map((d) => d.balanceCents);
	const paidOffIn: number[] = debts.map((d) => (d.balanceCents > 0 ? 0 : -1));
	const history: number[] = [sum(left)];
	let interestCents = 0;
	let month = 0;
	while (left.some((b) => b > 0) && month < MONTH_LIMIT) {
		month += 1;
		debts.forEach((d, i) => {
			if (left[i] <= 0) return;
			const interest = Math.round((left[i] * d.aprPercent) / 100 / 12);
			left[i] += interest;
			interestCents += interest;
		});
		let cash = budgetCents;
		debts.forEach((d, i) => {
			const pay = Math.min(d.minimumCents, left[i], cash);
			left[i] -= pay;
			cash -= pay;
		});
		for (const i of order) {
			if (cash <= 0) break;
			const pay = Math.min(left[i], cash);
			left[i] -= pay;
			cash -= pay;
		}
		left.forEach((b, i) => {
			if (b === 0 && paidOffIn[i] === 0) paidOffIn[i] = month;
		});
		history.push(sum(left));
	}
	const finished = left.every((b) => b <= 0);
	return { months: finished ? month : null, interestCents, order, paidOffIn, history };
};

export interface Card { label: string; balanceCents: number; limitCents: number }

export const utilizationExample: Card[] = [
	{ label: 'Card A', balanceCents: 180000, limitCents: 200000 },
	{ label: 'Card B', balanceCents: 20000, limitCents: 600000 },
];

export const utilization = (cards: Card[]) => {
	const balance = sum(cards.map((c) => c.balanceCents));
	const limit = sum(cards.map((c) => c.limitCents));
	return {
		overall: limit > 0 ? balance / limit : null,
		each: cards.map((c) => (c.limitCents > 0 ? c.balanceCents / c.limitCents : null)),
		balance,
		limit,
	};
};
