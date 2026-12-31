import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const script = join(import.meta.dirname, 'swiftTestsFinished.sh');
const started = '◇ Test run started.';
const passed = '✔ Test run with 14 tests in 0 suites passed after 17.844 seconds.';

const accepts = (runs: number, ...lines: string[]) => {
	const folder = mkdtempSync(join(tmpdir(), 'swift-tests-'));
	try {
		const log = join(folder, 'run.log');
		writeFileSync(log, `${lines.join('\n')}\n`);
		return spawnSync('bash', [script, log, `${runs}`]).status === 0;
	} finally {
		rmSync(folder, { recursive: true });
	}
};

test('every run that started has to finish with a pass', () => {
	assert.ok(accepts(1, started, passed));
	assert.ok(accepts(2, started, '✔ Test run with 1 test in 1 suite passed after 0.2 seconds.', started, passed));
	assert.ok(accepts(1, started, '✔ Test run with 9 tests in 2 suites passed after 3.1 seconds with 1 known issue.'));
});

test('a run that quits halfway is not a pass', () => {
	assert.ok(!accepts(1, started, '✔ Test one() passed after 0.1 seconds.', '◇ Test two() started.'));
	assert.ok(!accepts(2, started, '◇ Test two() started.', started, passed));
});

test('a bundle that quits before its run starts is not a pass', () => {
	assert.ok(!accepts(3, started, passed, started, passed));
});

test('neither is a failed run, or no run at all', () => {
	assert.ok(!accepts(1, started, '✘ Test run with 14 tests in 3 suites failed after 9.2 seconds with 1 issue.'));
	assert.ok(!accepts(1, 'Build complete!'));
});
