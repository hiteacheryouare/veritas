import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { artFiles } from './exports.ts';
import { box } from './geometry.ts';
import { drawMark, marks, markSize } from './marks.ts';
import { plate, print, type Size } from './plate.ts';
import { drawVignette, vignettes, vignetteSize } from './vignettes.ts';

const sizes: Size[] = ['small', 'large'];
const families = [
	{ names: Object.keys(marks), side: markSize, draw: drawMark },
	{ names: Object.keys(vignettes), side: vignetteSize, draw: drawVignette },
];
const pieces = families.flatMap(({ names, side, draw }) => names.flatMap((name) => sizes.map((size) => ({ title: `${name}, ${size}`, side, markup: draw(name, size), again: () => draw(name, size) }))));

const points = (d: string) => [...d.matchAll(/M([^l]+)l([^Mz]*)/g)].flatMap(([, start, steps]) => {
	const numbers = (text: string) => text.match(/-?(?:\d+\.\d+|\.\d+|\d+)/g)!.map(Number);
	let [x, y] = numbers(start);
	const moves = numbers(steps);
	return [[x, y], ...Array.from({ length: moves.length / 2 }, (_, i) => [x += moves[i * 2], y += moves[i * 2 + 1]])];
});

test('every piece comes out the same twice and no two are alike', () => {
	for (const { title, markup, again } of pieces) {
		assert.equal(markup, again(), title);
		assert.doesNotMatch(markup, /NaN|undefined|Infinity/, title);
	}
	assert.equal(new Set(pieces.map(({ markup }) => markup)).size, pieces.length);
});

test('every piece has a green mark', () => {
	assert.deepEqual(pieces.filter(({ markup }) => !markup.includes('var(--mark')).map(({ title }) => title), []);
});

test('every piece stays inside its square, stroke and all', () => {
	const over = pieces.flatMap(({ title, side, markup }) => {
		const worst = Math.max(...[...markup.matchAll(/ d="([^"]+)"(?:[^>]*?stroke-width="([\d.]+)")?/g)].flatMap(([, d, width]) =>
			points(d).map(([x, y]) => Number(width ?? 0) / 2 - Math.min(x, y, side - x, side - y))));
		return worst > 0.01 * side ? [`${title}: ${worst.toFixed(1)}`] : [];
	});
	assert.deepEqual(over, []);
});

test('every path can draw itself in, and the order runs from first to last', () => {
	for (const { title, markup } of pieces) {
		const paths = [...markup.matchAll(/<path [^>]+>/g)].map(([tag]) => tag);
		assert.deepEqual(paths.filter((tag) => !/class="ink" style="--at:[\d.]+".* pathLength="[\d.]+"/.test(tag)), [], title);
		const starts = paths.map((tag) => Number(tag.match(/--at:([\d.]+)/)![1]));
		assert.deepEqual(starts, starts.toSorted((a, b) => a - b), title);
		assert.equal(starts.at(-1), 1, title);
	}
});

test('a shape in front takes away the lines behind it', () => {
	const p = plate({ large: true, rim: 2, line: 1, fine: 1, gap: 4, halo: 2 });
	p.rim([[0, 50], [100, 50]]);
	p.body(box(40, 40, 20, 20));
	const [line] = print(p).match(/ d="[^"]+"/)!;
	assert.deepEqual(points(line), [[0, 50], [38, 50], [62, 50], [100, 50]]);
});

test('a solid is never left half covered', () => {
	const p = plate({ large: true, rim: 2, line: 1, fine: 1, gap: 4, halo: 0 });
	p.solid(box(0, 0, 10, 10));
	assert.throws(() => p.cover(box(5, 5, 20, 20)), /cover a solid completely/);
	p.cover(box(-5, -5, 20, 20));
	assert.equal(p.press.solids.length, 0);
});

test('design/art holds what the code draws (run `npm run art` after a change)', () => {
	const folder = new URL('../../../../../design/art/', import.meta.url);
	const files = artFiles(readFileSync(new URL('../../styles/_palette.scss', import.meta.url), 'utf8'));
	const saved = readdirSync(folder, { recursive: true, encoding: 'utf8' }).filter((name) => name.endsWith('.svg')).map((name) => name.replaceAll('\\', '/'));
	assert.deepEqual(saved.toSorted(), [...files.keys()].toSorted());
	assert.deepEqual(saved.filter((name) => readFileSync(new URL(name, folder), 'utf8').replaceAll('\r\n', '\n') !== files.get(name)), []);
});
