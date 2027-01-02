import assert from 'node:assert/strict';
import { test } from 'node:test';
import { coverEngraving } from './cover.ts';

test('an article keeps the same cover on every build and two articles get different ones', () => {
	assert.deepEqual(coverEngraving('zero-sum-budgeting'), coverEngraving('zero-sum-budgeting'));
	assert.notDeepEqual(coverEngraving('zero-sum-budgeting'), coverEngraving('bills-that-dont-come-every-month'));
});

test('a cover stays inside its frame', () => {
	for (const seed of ['a', 'emergency-fund', 'your-pay-stub', 'credit-card-interest', 'car-loans']) {
		const { dial, width, height } = coverEngraving(seed);
		assert.ok(dial.x - dial.radius > 25 && dial.x + dial.radius < width - 25, seed);
		assert.ok(dial.y - dial.radius > 25 && dial.y + dial.radius < height - 25, seed);
	}
});
