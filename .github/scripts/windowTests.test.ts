import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const root = join(import.meta.dirname, '../..');
const sources = join(root, 'apps/macos/Packages/VeritasMacUI/Tests/VeritasMacUITests');
const workflow = readFileSync(join(root, '.github/workflows/ci.yml'), 'utf8');

/** Every test, by the name `swift test` matches its filters against. */
const tests = readdirSync(sources).filter((name) => name.endsWith('.swift')).flatMap((name) => {
	let suite = '';
	let isTest = false;
	const found: string[] = [];
	for (const line of readFileSync(join(sources, name), 'utf8').split(/\r?\n/)) {
		suite = /^(?:@\w+ )*(?:final )?(?:struct|class|extension|enum|actor) (\w+)/.exec(line)?.[1] ?? suite;
		if (/^\s*@Test\b/.test(line)) isTest = true;
		const method = /\bfunc (\w+)\(/.exec(line)?.[1];
		if (isTest && method) {
			found.push(`VeritasMacUITests.${suite}/${method}()`);
			isTest = false;
		}
	}
	return found;
});

const shards = ['a', 'b', 'rest'].map((shard) => {
	const { status, stdout } = spawnSync('bash', [join(import.meta.dirname, 'windowTests.sh'), shard], { encoding: 'utf8' });
	assert.equal(status, 0);
	const words = stdout.trimEnd().split('\n');
	const patterns = (option: string) => words.flatMap((word, index) => (words[index - 1] === option ? [word] : []));
	return { shard, only: patterns('--filter'), skipped: patterns('--skip') };
});
const matches = (patterns: string[], name: string) => patterns.some((pattern) => new RegExp(pattern).test(name));
const runs = (name: string) => shards.filter(({ only, skipped }) => (!only.length || matches(only, name)) && !matches(skipped, name)).map(({ shard }) => shard);

const alone = [...workflow.matchAll(/swiftTests\.sh.*--filter '([^']+)'/g)].map(([, pattern]) => pattern);
const localOnly = /^VeritasMacUITests\.TourScreenshotTests\/(theCardSaysItsStepAndPosition|theLongestCardDrawsAllOfItsWords)\(/;

test('every window test runs once: in one shard, or in a step of its own', () => {
	assert.ok(tests.length > 900, `${tests.length} tests found`);
	const wrong = tests.filter((name) => runs(name).length + alone.filter((pattern) => new RegExp(pattern).test(name)).length !== (localOnly.test(name) ? 0 : 1));
	assert.deepEqual(wrong, []);
});

test('a new suite runs in the last shard', () => {
	assert.deepEqual(runs('VeritasMacUITests.SomethingNewTests/works()'), ['rest']);
	assert.deepEqual(runs('VeritasMacUITests.TaxPDFTestsForLater/works()'), ['rest'], 'a longer name is another suite');
});

test('every suite a shard names is there to run', () => {
	const suites = new Set(tests.map((name) => name.slice(name.indexOf('.') + 1, name.indexOf('/'))));
	const named = shards.flatMap(({ only }) => only.flatMap((pattern) => pattern.replace(/^\\\.\(|\)\/$/g, '').split('|')));
	assert.ok(named.length > 40);
	assert.deepEqual(named.filter((suite) => !suites.has(suite)), []);
});

test('the workflow runs every shard', () => {
	assert.match(workflow, /shard: \[a, b, rest\]/);
});
