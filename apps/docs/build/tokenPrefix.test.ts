import assert from 'node:assert/strict';
import { test } from 'node:test';
import postcss from 'postcss';
import { bootstrapPrefix } from './bootstrapPrefix.ts';
import { tokenPrefix } from './tokenPrefix.ts';

const plugin = tokenPrefix({
	css: ':root { --bs-fg-body: #000; --bs-drawer-inline: 0; }',
	scripts: ['style.getPropertyValue("--drawer-inline")'],
});

const run = (css: string, from: string) => postcss([plugin]).process(css, { from }).css;

test('Bootstrap tokens gain the prefix and everything else keeps its name', () => {
	const css = 'a { --fg-body: red; --vt-band: blue; color: var(--fg-body, var(--vt-band)); }';
	assert.equal(run(css, 'site.scss'), 'a { --bs-fg-body: red; --vt-band: blue; color: var(--bs-fg-body, var(--vt-band)); }');
});

test('a token the scripts read bare stays bare', () => {
	assert.equal(run('a { --drawer-inline: 1; }', 'site.scss'), 'a { --drawer-inline: 1; }');
});

test('a prefixed name is not prefixed twice', () => {
	assert.equal(run('a { color: var(--bs-fg-body); }', 'site.scss'), 'a { color: var(--bs-fg-body); }');
});

test('the installed Bootstrap still gives the pass its tokens', () => {
	const css = postcss([bootstrapPrefix]).process('a { --fg-body: red; --drawer-bg: red; --drawer-inline: 1; }', { from: 'site.scss' }).css;
	assert.equal(css, 'a { --bs-fg-body: red; --bs-drawer-bg: red; --drawer-inline: 1; }');
});
