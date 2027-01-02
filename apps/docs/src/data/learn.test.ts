import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	balanceStates, billMath, bills, cardCycle, cardEvents, cardExample, debtExample, emergencyExample, emergencyPlan, holdingEnvelope, incomeExample, incomeStats,
	paycheckCents, payoff, payStub, sawtooth, utilization, utilizationExample, withholdingExample, withholdingFix,
} from './learn.ts';

test('the three plans are measured against the $3,200.00 that arrived', () => {
	assert.equal(paycheckCents, 320000);
	assert.deepEqual(balanceStates.map((s) => paycheckCents - s.assigned), [30000, 0, -15000]);
});

test("bills that don't come monthly divide and round up as in ZS-1.9", () => {
	const [insurance, registration] = bills.map(billMath);
	assert.deepEqual([insurance.perYear, insurance.steady, insurance.untilNext], [144000, 12000, 18000]);
	assert.deepEqual([registration.steady, registration.steady * 12, registration.extra], [834, 10008, 8]);
	assert.equal(sawtooth.monthlyCents, insurance.steady);
	assert.equal(sawtooth.monthlyCents * sawtooth.dueMonths[0], sawtooth.billCents);
});

test("an envelope that already holds the bill needs nothing more before it's due", () => {
	assert.equal(billMath({ ...bills[0], savedCents: 72000 }).untilNext, 0);
	assert.equal(billMath({ ...bills[0], savedCents: 36000 }).untilNext, 9000);
});

test("a due date past the bill's own cycle counts as the end of that cycle", () => {
	const quarterly = { label: '', amountCents: 30000, perYear: 4 as const, dueInMonths: 12, savedCents: 0 };
	assert.equal(billMath(quarterly).untilNext, 10000);
	assert.equal(billMath({ ...quarterly, perYear: 12 }).untilNext, 30000);
	assert.equal(billMath({ ...quarterly, dueInMonths: 2 }).untilNext, 15000);
});

test('the emergency fund example reaches three months of costs in 23 months', () => {
	assert.deepEqual(emergencyPlan(emergencyExample.monthlyCents, emergencyExample.months, emergencyExample.savedCents, emergencyExample.perMonthCents), {
		targetCents: 784500,
		missingCents: 664500,
		monthsToGo: 23,
	});
	assert.equal(emergencyPlan(100000, 3, 300000, 0).monthsToGo, 0);
	assert.equal(emergencyPlan(100000, 3, 0, 0).monthsToGo, null);
});

test('paying yourself the lowest month never runs the holding envelope short, the average does', () => {
	const stats = incomeStats(incomeExample);
	assert.deepEqual(stats, { lowest: 215000, average: 340833, total: 4090000 });
	const low = holdingEnvelope(incomeExample, stats.lowest);
	assert.deepEqual([low.short, low.lowest, low.end], [0, 0, 1510000]);
	const avg = holdingEnvelope(incomeExample, stats.average);
	assert.deepEqual([avg.short, avg.lowest, avg.end], [5, -257499, 4]);
	assert.deepEqual(holdingEnvelope(incomeExample, stats.average, 260000).short, 0);
});

test('the pay stub follows the 2027 Pub. 15-T percentage method and FICA rates', () => {
	const stub = payStub(5);
	assert.deepEqual(
		[stub.retirementCents, stub.incomeTaxWagesCents, stub.federalCents, stub.ficaWagesCents, stub.socialSecurityCents, stub.medicareCents, stub.netCents],
		[12000, 219500, 17694, 231500, 14353, 3357, 183646],
	);
	const six = payStub(6);
	assert.deepEqual([six.federalCents, six.netCents, stub.netCents - six.netCents], [17406, 181534, 2112]);
});

test('withholding check closes the two-earner gap from the W-4 example', () => {
	const w = withholdingExample;
	assert.deepEqual(withholdingFix(w.expectedTaxCents, w.withheldCents, w.perPaycheckCents, w.paychecksLeft), { projectedCents: 558402, gapCents: 431998, changeCents: 16616 });
	assert.equal(withholdingFix(100000, 0, 5000, 26).changeCents, -1154);
	assert.equal(withholdingFix(100000, 0, 5000, 0).changeCents, 0);
});

test('card interest is the daily balances times the daily rate', () => {
	const cycle = cardCycle(cardExample.startCents, cardEvents(cardExample.paymentDay), cardExample.days, cardExample.aprPercent);
	assert.equal(cycle.daily.reduce((a, b) => a + b, 0), 3237400);
	assert.equal(cycle.interestCents, 2129);
	assert.equal(cycle.endCents, 106000);
	assert.deepEqual([2, 25, 31].map((d) => cardCycle(cardExample.startCents, cardEvents(d), 31, 24).interestCents), [1800, 2556, 2753]);
	assert.equal(cardCycle(0, cardExample.purchases, 31, 24).interestCents, 340);
	const overpaid = cardCycle(cardExample.startCents, cardEvents(1, 200000), 31, 24);
	assert.deepEqual([overpaid.interestCents, overpaid.averageCents, overpaid.endCents], [0, 0, -44000]);
});

test('highest rate first costs less interest than smallest balance first in the example', () => {
	const rate = payoff(debtExample.debts, debtExample.budgetCents, 'rate');
	const small = payoff(debtExample.debts, debtExample.budgetCents, 'balance');
	assert.deepEqual([rate.months, rate.interestCents, rate.paidOffIn], [24, 229869, [21, 24, 23]]);
	assert.deepEqual([small.months, small.interestCents, small.paidOffIn], [25, 263617, [25, 12, 5]]);
	const minimumsOnly = payoff(debtExample.debts, 28500, 'rate');
	assert.deepEqual([minimumsOnly.months, minimumsOnly.interestCents], [56, 607807]);
	assert.equal(payoff(debtExample.debts, 10000, 'rate').months, null);
});

test('utilization is total balances over total limits, and per card', () => {
	const u = utilization(utilizationExample);
	assert.equal(u.overall, 0.25);
	assert.deepEqual(u.each.map((x) => x && Math.round(x * 100)), [90, 3]);
	assert.equal(utilization([{ label: '', balanceCents: 0, limitCents: 0 }]).overall, null);
});
