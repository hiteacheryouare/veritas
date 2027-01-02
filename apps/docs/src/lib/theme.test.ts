import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import { nextTheme, parseTheme, themeKey, type ThemeChoice } from './theme.ts';

const threePresses = (systemIsDark: boolean) => {
	const seen: ThemeChoice[] = [];
	let choice: ThemeChoice = 'system';
	for (let press = 0; press < 3; press++) {
		choice = nextTheme(choice, systemIsDark);
		seen.push(choice);
	}
	return seen;
};

test('the first press always changes what is on screen, and three presses come back to System', () => {
	assert.deepEqual(threePresses(false), ['dark', 'light', 'system']);
	assert.deepEqual(threePresses(true), ['light', 'dark', 'system']);
});

test('anything unexpected in storage means System', () => {
	assert.deepEqual([null, undefined, '', 'sepia', 'light', 'dark'].map(parseTheme), ['system', 'system', 'system', 'system', 'light', 'dark']);
});

const boot = (getItem: (key: string) => string | null) => {
	const dataset: Record<string, string> = {};
	runInNewContext(readFileSync(new URL('./themeBoot.js', import.meta.url), 'utf8'), {
		localStorage: { getItem },
		document: { documentElement: { dataset } },
	});
	return dataset.bsTheme;
};

test('the script in the head applies a saved choice and leaves System to the browser', () => {
	assert.equal(boot((key) => (key === themeKey ? 'dark' : null)), 'dark');
	assert.equal(boot((key) => (key === themeKey ? 'light' : null)), 'light');
	assert.equal(boot(() => null), undefined);
});

test('the script in the head survives a browser that blocks storage', () => {
	assert.equal(boot(() => { throw new Error('blocked'); }), undefined);
});
