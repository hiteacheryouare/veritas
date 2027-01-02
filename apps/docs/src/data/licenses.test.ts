import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { appPackages, sitePackages } from './licenses.ts';

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8');

test('every version listed for the app is the one in the third-party notices', () => {
	const notices = read('../../../../THIRD_PARTY_NOTICES.md');
	const addresses = ({ version, href }: { version?: string; href: string }) => version === undefined || notices.split('\n').some((line) => line.includes(version) && line.includes(href));
	assert.deepEqual(appPackages.filter((entry) => !addresses(entry)).map(({ name }) => name), []);
});

test('every package listed for the website is installed, and everything a page imports is listed', () => {
	const { devDependencies } = JSON.parse(read('../../package.json')) as { devDependencies: Record<string, string> };
	assert.deepEqual(sitePackages.filter((entry) => !(entry.package in devDependencies)).map(({ name }) => name), []);
	const served = new Set(sitePackages.filter((entry) => entry.served).map((entry) => entry.package));
	const notServed = new Set(['@floating-ui/dom', 'vanilla-calendar-pro', '@astrojs/check', 'oxlint', 'typescript']);
	const unlisted = Object.keys(devDependencies).filter((name) => !served.has(name) && !notServed.has(name) && !sitePackages.some((entry) => entry.package === name));
	assert.deepEqual(unlisted, []);
});
