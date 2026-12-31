import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { JOBS, jobsFor } from './ciJobs.ts';

const root = join(import.meta.dirname, '../..');
const workflow = readFileSync(join(root, '.github/workflows/ci.yml'), 'utf8');

const cases: [string, string[], string[]][] = [
	['a core fix skips the window tests', ['crates/veritas-forecast/src/earlier.rs', 'docs/finance/forecasting.md'], ['rust', 'perf', 'swift', 'app']],
	['a change to the bridge runs the window tests', ['crates/veritas-ffi/src/forecast.rs'], ['rust', 'perf', 'swift', 'app', 'windows']],
	['a guide page runs only the website', ['apps/docs/src/content/docs/guide/forecast.mdx'], ['docs']],
	['a website picture also runs the picture list tests', ['apps/docs/src/assets/screenshots/budget-light.png'], ['docs', 'windows']],
	['a screen skips the core', ['apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Accounts/AccountsScreen.swift'], ['swift', 'app', 'windows']],
	['a click test only has to build', ['apps/macos/VeritasUITests/StatementsJourneyTests.swift'], ['app']],
	['the encryption also runs on Linux', ['crates/veritas-vault/src/lib.rs'], ['rust', 'vault', 'swift', 'app']],
	['a spec the core reads runs the core', ['docs/finance/proposals.md'], ['rust']],
	['the workflow itself runs only the scripts', ['.github/workflows/ci.yml', '.github/scripts/mergeBar.ts'], []],
	['two areas run both', ['apps/docs/astro.config.mjs', 'tools/actual-oracle/package.json'], ['rust', 'docs', 'oracle']]
];

for (const [name, paths, jobs] of cases) {
	test(name, () => assert.deepEqual(jobsFor(paths), jobs));
}

test('a path no rule knows runs everything', () => {
	for (const path of ['Cargo.lock', 'rust-toolchain.toml', '.nvmrc', 'THIRD_PARTY_NOTICES.md', 'somewhere/new.txt']) {
		assert.deepEqual(jobsFor(['PLAN.md', path]), [...JOBS], path);
	}
});

test('anything but a pull request runs everything', () => {
	const { status, stdout } = spawnSync(process.execPath, [join(import.meta.dirname, 'ciJobs.ts')], {
		encoding: 'utf8',
		env: { ...process.env, GITHUB_EVENT_NAME: 'push', GITHUB_OUTPUT: '' }
	});
	assert.equal(status, 0);
	assert.equal(stdout.trim(), `Running: scripts, ${JOBS.join(', ')}`);
});

/// GitHub counts a skipped required check as passed, so a failed plan has to run the job, not skip it.
test('every planned job runs when the plan fails', () => {
	for (const job of JOBS) {
		const condition = `if: \${{ !cancelled() && (needs.plan.result != 'success' || contains(needs.plan.outputs.jobs, '"${job}"')) }}`;
		assert.equal(workflow.split(condition).length - 1, 1, job);
	}
	assert.equal(workflow.match(/^ {4}needs: plan$/gm)?.length, JOBS.length);
});
