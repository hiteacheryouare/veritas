import assert from 'node:assert/strict';
import { test } from 'node:test';
import { couple, split } from './sharedCosts.ts';

test('$3,600 of shared costs split evenly and by take-home pay', () => {
	const s = split(couple);
	assert.deepEqual(s.even, { first: 180_000, second: 180_000 });
	assert.deepEqual(s.proportional, { first: 217_674, second: 142_326 });
	assert.equal(couple.firstCents - s.proportional.first, 302_326);
	assert.equal(couple.secondCents - s.proportional.second, 197_674);
	assert.equal(Math.round(s.firstPercent), 60);
});

test('the two shares always add up to the shared costs', () => {
	for (const h of [{ firstCents: 1, secondCents: 2, sharedCents: 100 }, { firstCents: 0, secondCents: 0, sharedCents: 101 }, { firstCents: 333, secondCents: 333, sharedCents: 1 }]) {
		const s = split(h);
		assert.equal(s.even.first + s.even.second, h.sharedCents);
		assert.equal(s.proportional.first + s.proportional.second, h.sharedCents);
	}
});
