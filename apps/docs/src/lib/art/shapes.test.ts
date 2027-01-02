import assert from 'node:assert/strict';
import { test } from 'node:test';
import { guilloche, lathe, ribbonPattern, rosette } from './shapes.ts';

const anchors = (markup: string) => {
	const cut = markup.match(/ d="(M[^"]+)"/)![1];
	const [x, y] = cut.match(/^M(-?[\d.]+) ?(-?[\d.]+)/)!.slice(1).map(Number);
	let pen = [x, y];
	return [pen, ...[...cut.matchAll(/[cs]([^csZ]+)/g)].map(([, numbers]) => {
		const [dx, dy] = numbers.match(/-?(?:\d+\.\d+|\.\d+|\d+)/g)!.map(Number).slice(-2);
		pen = [pen[0] + dx, pen[1] + dy];
		return pen;
	})];
};

const turns = (markup: string) => [...markup.matchAll(/rotate\(([\d.]+)\)/g)].map((m) => Number(m[1]));

test('a closed cut ends where it began', () => {
	for (const shape of [guilloche(204, 13, 40, 9), rosette(128, 12, 0.1), lathe({ inner: 292, outer: 368, lobes: 20, waves: 2, step: 5 })]) {
		const points = anchors(shape);
		assert.ok(Math.hypot(points[0][0] - points.at(-1)![0], points[0][1] - points.at(-1)![1]) < 0.01);
	}
});

test('lathe work stays between its two radii', () => {
	for (const [x, y] of anchors(lathe({ inner: 146, outer: 256, lobes: 12, waves: 2, step: 3, outerSwell: 28 }))) {
		const radius = Math.hypot(x, y);
		assert.ok(radius > 145.8 && radius < 256.2, String(radius));
	}
});

test('lathe work turns one cut onto the next lobe until the pattern closes', () => {
	assert.deepEqual(turns(lathe({ inner: 10, outer: 90, lobes: 12, waves: 2, step: 3 })), [30, 60, 90]);
	assert.equal(turns(lathe({ inner: 10, outer: 90, lobes: 7, waves: 1, step: 1 })).length, 6);
});

test('a ribbon tile hands each strand to the next one at the same height', () => {
	const length = 180;
	const points = anchors(ribbonPattern({ top: 3, bottom: 57, length, waves: 3, strands: 7, swell: 13 }, 60));
	assert.ok(Math.abs(points.at(-1)![0] - 7 * length) < 0.11);
	assert.ok(Math.abs(points[0][1] - points.at(-1)![1]) < 0.11);
	assert.ok(points.every(([, y]) => y >= 2.9 && y <= 57.1));
});
