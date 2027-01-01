import { spawnSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';

export const JOBS = ['rust', 'vault', 'docs', 'oracle', 'app', 'windows'] as const;
export type Job = typeof JOBS[number];

const CORE: Job[] = ['rust', 'app'];
const SCREENS: Job[] = ['app', 'windows'];

/// The first match decides. `scripts` always runs, so an empty list means only that.
const AFFECTS: [RegExp, readonly Job[]][] = [
	[/^crates\/veritas-vault\//, ['vault', 'rust', 'app']],
	[/^crates\/(veritas-actual\/manifest|veritas-engine\/tests\/fixtures)\//, [...CORE, 'oracle']],
	[/^(crates\/veritas-(ffi|mcp)|contracts)\//, [...CORE, 'windows']],
	[/^(crates|xtask)\//, CORE],
	[/^fixtures\/synthetic\//, [...CORE, 'windows', 'oracle']],
	[/^tools\/actual-oracle\//, ['oracle', 'rust']],
	[/^apps\/docs\/src\/(data\/screenshots\.ts$|assets\/screenshots\/)/, ['docs', 'windows']],
	[/^apps\/docs\//, ['docs']],
	[/^apps\/macos\/VeritasUITests\//, []],
	[/^apps\/macos\/[^/]+\.entitlements$/, [...SCREENS, 'rust']],
	[/^apps\/macos\/Packages\/VeritasKit\/Sources\/VeritasKit\/Bridge\//, [...SCREENS, 'rust']],
	[/^apps\/macos\/Packages\/VeritasMacUI\/Sources\/VeritasMacUI\/Resources\/BankLogos\//, [...SCREENS, 'rust']],
	[/^apps\/macos\//, SCREENS],
	[/^design\//, ['app', 'windows', 'docs']],
	[/^docs\//, ['rust']],
	[/^\.github\/scripts\/swiftTests/, SCREENS],
	[/^\.github\/scripts\/windowTests/, ['windows']],
	[/^\.github\/workflows\/ci\.yml$/, JOBS],
	[/^\.(github|claude|agents)\//, []],
	[/^(PLAN|AGENTS|CLAUDE)\.md$/, []]
];

/// A path no rule knows runs everything.
export const jobsFor = (paths: string[]): Job[] => {
	const needed = new Set(paths.flatMap((path) => AFFECTS.find(([pattern]) => pattern.test(path))?.[1] ?? JOBS));
	return JOBS.filter((job) => needed.has(job));
};

/// A pull request is checked out as its merge into the base, so its first parent is the base.
const changedPaths = (): string[] => {
	const { status, stdout, stderr } = spawnSync('git', ['diff', '--name-only', '--no-renames', '-z', 'HEAD^1', 'HEAD'], { encoding: 'utf8' });
	if (status !== 0) throw new Error(`git diff failed: ${stderr}`);
	return stdout.split('\0').filter(Boolean);
};

if (import.meta.main) {
	const jobs = process.env.GITHUB_EVENT_NAME === 'pull_request' ? jobsFor(changedPaths()) : JOBS;
	console.log(`Running: ${['scripts', ...jobs].join(', ')}`);
	if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `jobs=${JSON.stringify(jobs)}\n`);
}
