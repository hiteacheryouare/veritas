import assert from 'node:assert/strict';
import { test } from 'node:test';
import { amortize, byYear, carLoan, sum } from './loanSchedule.ts';

test('the $25,000 loan at 7.5% over 60 months matches the article', () => {
	const { payment, rows } = amortize(carLoan);
	assert.equal(payment, 50095);
	assert.equal(rows.length, 60);
	assert.deepEqual(rows[0], { month: 1, interestCents: 15625, principalCents: 34470, balanceCents: 2465530 });
	assert.deepEqual([rows[29].interestCents, rows[29].principalCents], [8799, 41296]);
	assert.deepEqual([rows[59].interestCents, rows[59].principalCents], [311, 49780]);
	assert.equal(sum(rows, 'interestCents'), 505696);
	assert.equal(sum(rows, 'principalCents'), carLoan.principalCents);
	assert.deepEqual(byYear(rows).map((y) => y.interestCents), [172981, 139743, 103922, 65324, 23726]);
	assert.equal(byYear(rows)[0].balanceCents, 2071841);
	assert.equal(rows.findIndex((r) => r.balanceCents <= carLoan.principalCents / 2) + 1, 33);
});

test('a longer or shorter term and an extra $100 a month', () => {
	const long = amortize({ ...carLoan, months: 72 });
	assert.deepEqual([long.payment, long.rows.length, sum(long.rows, 'interestCents')], [43225, 72, 612220]);
	const short = amortize({ ...carLoan, months: 48 });
	assert.deepEqual([short.payment, sum(short.rows, 'interestCents')], [60447, 401469]);
	const extra = amortize({ ...carLoan, extraCents: 10000 });
	assert.deepEqual([extra.rows.length, sum(extra.rows, 'interestCents')], [49, 404326]);
	const last = extra.rows.at(-1)!;
	assert.equal(last.interestCents + last.principalCents, 19766);
});

test('a loan with no interest divides evenly and ends on time', () => {
	const { payment, rows } = amortize({ principalCents: 100000, rateMilli: 0, months: 3, extraCents: 0 });
	assert.equal(payment, 33334);
	assert.deepEqual(rows.map((r) => r.principalCents), [33334, 33334, 33332]);
});
