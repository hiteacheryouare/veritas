import assert from 'node:assert/strict';
import { test } from 'node:test';
import { lace, ring, rosette } from './engrave.ts';

const anchors = (path: string) => {
	const [x, y] = path.match(/^M(-?[\d.]+) ?(-?[\d.]+)/)!.slice(1).map(Number);
	let pen = [x, y];
	return [pen, ...[...path.matchAll(/[cs]([^csZ]+)/g)].map(([, numbers]) => {
		const [dx, dy] = numbers.match(/-?(?:\d+\.\d+|\.\d+|\d+)/g)!.map(Number).slice(-2);
		pen = [pen[0] + dx, pen[1] + dy];
		return pen;
	})];
};

test('a closed strand ends where it began', () => {
	for (const path of [ring(240, 240, 204, 13, 40), rosette(240, 240, 128, 12)]) {
		const points = anchors(path);
		assert.ok(Math.hypot(points[0][0] - points.at(-1)![0], points[0][1] - points.at(-1)![1]) < 0.01);
	}
});

test('every point of a ring stays between its two radii', () => {
	for (const [x, y] of anchors(ring(240, 240, 204, 13, 40))) {
		const radius = Math.hypot(x - 240, y - 240);
		assert.ok(radius > 190.8 && radius < 217.2, String(radius));
	}
});

test('a lace strand crosses its whole length inside its height', () => {
	const points = anchors(lace(96, 12, 10, 48));
	assert.ok(Math.abs(points.at(-1)![0] - 96) < 0.01);
	assert.ok(points.every(([, y]) => y >= 2 && y <= 22));
});
