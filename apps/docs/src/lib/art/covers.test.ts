import assert from 'node:assert/strict';
import { readdirSync } from 'node:fs';
import { test } from 'node:test';
import { coverFor, covers } from './covers.ts';
import { still } from './shapes.ts';

const articles = readdirSync(new URL('../../content/docs/learn/', import.meta.url))
	.filter((file) => file.endsWith('.mdx'))
	.map((file) => file.replace(/\.mdx$/, ''));

test('every Learn article has its own cover and every cover has an article', () => {
	assert.deepEqual(Object.keys(covers).toSorted(), articles.toSorted());
	assert.equal(new Set(articles.map((slug) => coverFor(slug).markup)).size, articles.length);
	assert.throws(() => coverFor('no-such-article'), /needs a cover/);
});

test('the covers can share a page without their shapes getting mixed up', () => {
	const page = articles.map((slug) => coverFor(slug).markup).join('');
	const ids = [...page.matchAll(/ id="([^"]+)"/g)].map((m) => m[1]);
	assert.equal(new Set(ids).size, ids.length);
	const used = [...page.matchAll(/(?:href="#|url\(#)([^")]+)/g)].map((m) => m[1]);
	assert.deepEqual(used.filter((id) => !ids.includes(id)), []);
});

test('a cover is drawn the same way every time', () => {
	for (const slug of articles) {
		const { markup } = coverFor(slug);
		assert.equal(markup, coverFor(slug).markup);
		assert.doesNotMatch(markup, /NaN|undefined|Infinity/, slug);
	}
});

test('every shape in a cover belongs to a layer that draws itself in', () => {
	for (const slug of articles) {
		let inks = 0;
		const open: boolean[] = [];
		for (const [tag, closing, name] of coverFor(slug).markup.matchAll(/<(\/?)(\w+)[^>]*>/g)) {
			if (closing) inks -= open.pop() ? 1 : 0;
			else if (!tag.endsWith('/>')) {
				open.push(tag.includes('class="ink"'));
				inks += open.at(-1) ? 1 : 0;
			} else {
				assert.ok(inks > 0, `${slug}: ${tag.slice(0, 80)}`);
				if (name !== 'use') assert.match(tag, /pathLength="|class="dotted"/, slug);
			}
		}
	}
});

test('a still cover keeps its shapes and drops what only the drawing in needs', () => {
	for (const slug of articles) {
		const { markup } = coverFor(slug);
		assert.doesNotMatch(still(markup), /class="(ink|dotted)"|--at|pathLength/, slug);
		assert.deepEqual(still(markup).match(/<\/?\w+| d="[^"]+"/g), markup.match(/<\/?\w+| d="[^"]+"/g));
	}
});

test('every cover has a green mark', () => {
	assert.deepEqual(articles.filter((slug) => !coverFor(slug).markup.includes('var(--mark)')), []);
});
