import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseRate, parseWhole, showRate } from './rate.ts';

test('reads interest rates the way people type them', () => {
	assert.equal(parseRate('7.5'), 7500);
	assert.equal(parseRate(' 21.19 % '), 21190);
	assert.equal(parseRate('4'), 4000);
	assert.equal(parseRate(''), 0);
	assert.equal(parseRate('abc'), null);
	assert.equal(showRate(21190), '21.19%');
	assert.equal(showRate(7500), '7.5%');
});

test('whole numbers stay inside their range', () => {
	assert.equal(parseWhole('72', 1, 360, 60), 72);
	assert.equal(parseWhole('0', 1, 360, 60), 1);
	assert.equal(parseWhole('', 1, 360, 60), 60);
	assert.equal(parseWhole('1,000', 1, 360, 60), 360);
});
