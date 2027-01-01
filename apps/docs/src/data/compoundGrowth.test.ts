import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cardExample, grow, payDown, savingExample } from './compoundGrowth.ts';

test('$1,000 plus $100 a month at 4% for 30 years', () => {
	const years = grow(savingExample);
	assert.equal(years.length, 30);
	assert.deepEqual(years[0], { year: 1, balanceCents: 226300, depositedCents: 220000, interestCents: 6300 });
	assert.equal(years[9].balanceCents, 1621577);
	assert.equal(years[19].balanceCents, 3889998);
	assert.deepEqual(years[29], { year: 30, balanceCents: 7271837, depositedCents: 3700000, interestCents: 3571837 });
});

test('$3,000 on a card at 21.19% paid down at $100 and $200 a month', () => {
	assert.deepEqual(payDown(cardExample.balanceCents, cardExample.rateMilli, cardExample.paymentCents), { months: 44, interestCents: 131041 });
	assert.deepEqual(payDown(cardExample.balanceCents, cardExample.rateMilli, cardExample.fasterPaymentCents), { months: 18, interestCents: 51634 });
});

test('a payment that only covers the interest never pays the balance off', () => {
	assert.equal(payDown(300_000, 21_190, 5_000).months, Infinity);
});
