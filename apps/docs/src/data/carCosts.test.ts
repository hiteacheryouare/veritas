import assert from 'node:assert/strict';
import { test } from 'node:test';
import { car, carOptions } from './carCosts.ts';

test('the $32,000 car over three years, three ways', () => {
	assert.equal(car.loanPaymentCents, 56106);
	assert.equal(car.loanInterestCents, 466642);
	assert.equal(car.loanBalanceCents, 1246826);
	assert.equal(car.loanTotalInterestCents, 566378);
	assert.equal(car.leasePaymentCents, 50000);
	assert.deepEqual(carOptions.map((o) => o.totalCents), [1679565, 1916716, 1907054]);
	assert.deepEqual(carOptions.map((o) => o.parts.find((p) => p.kind === 'given up')!.cents), [399565, 170074, 107054]);
	assert.equal(car.downCents + car.loanPaymentCents * 36 - (car.residualCents - car.loanBalanceCents) + 170074, 1916716);
	assert.equal(car.leasePaymentCents * 36 + 107054, 1907054);
});
