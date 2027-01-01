import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { JOBS, jobsFor } from './ciJobs.ts';

const root = join(import.meta.dirname, '../..');
const workflow = readFileSync(join(root, '.github/workflows/ci.yml'), 'utf8').replaceAll('\r\n', '\n');

const cases: [string, string[], string[]][] = [
	['a core fix skips the window tests', ['crates/veritas-forecast/src/earlier.rs', 'docs/finance/forecasting.md'], ['rust', 'app']],
	['a change to the bridge runs the window tests', ['crates/veritas-ffi/src/forecast.rs'], ['rust', 'app', 'windows']],
	['a guide page runs only the website', ['apps/docs/src/content/docs/guide/forecast.mdx'], ['docs']],
	['a website picture also runs the picture list tests', ['apps/docs/src/assets/screenshots/budget-light.png'], ['docs', 'windows']],
	['a screen skips the core', ['apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Accounts/AccountsScreen.swift'], ['app', 'windows']],
	['a click test runs only by hand', ['apps/macos/VeritasUITests/StatementsJourneyTests.swift'], []],
	['the encryption also runs on Linux', ['crates/veritas-vault/src/lib.rs'], ['rust', 'vault', 'app']],
	['a spec the core reads runs the core', ['docs/finance/proposals.md'], ['rust']],
	['an entitlement runs the core test that keeps Veritas offline', ['apps/macos/Veritas.entitlements'], ['rust', 'app', 'windows']],
	['so does the app\'s side of the AI bridge', ['apps/macos/Packages/VeritasKit/Sources/VeritasKit/Bridge/BridgeModel.swift'], ['rust', 'app', 'windows']],
	['a bank logo runs the core\'s catalog test', ['apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Resources/BankLogos/PROVENANCE.md'], ['rust', 'app', 'windows']],
	['the Actual version pin runs the oracle', ['crates/veritas-actual/manifest/actual.json'], ['rust', 'oracle', 'app']],
	['so do the arithmetic answers taken from Actual', ['crates/veritas-engine/tests/fixtures/actual-arithmetic-vectors.json'], ['rust', 'oracle', 'app']],
	['an AI tool runs the window test for its words', ['crates/veritas-mcp/src/tools.rs'], ['rust', 'app', 'windows']],
	['the workflow runs everything', ['.github/workflows/ci.yml'], [...JOBS]],
	['a script runs only the script tests', ['.github/scripts/ciJobs.ts'], []],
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
		const planned = `(!needs.plan.outputs.jobs || contains(needs.plan.outputs.jobs, '"${job}"'))`;
		const own = workflow.split(`if: \${{ !cancelled() && ${planned} }}`).length - 1;
		const afterBindings = workflow.split(`if: \${{ !cancelled() && needs.bindings.result == 'success' && ${planned} }}`).length - 1;
		assert.equal(own + afterBindings, 1, job);
	}
});

test('done waits for every other job', () => {
	const jobs = [...workflow.slice(workflow.indexOf('\njobs:')).matchAll(/^ {2}([\w-]+):$/gm)].map(([, name]) => name);
	const needed = /^ {2}done:\n(?:.*\n)*? {4}needs: \[(.*)\]$/m.exec(workflow)?.[1].split(', ');
	assert.deepEqual(needed, jobs.filter((name) => name !== 'done'));
});
