import { readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { tokenPrefix } from './tokenPrefix.ts';

const require = createRequire(import.meta.url);
const scripts = dirname(require.resolve('bootstrap'));

export const bootstrapPrefix = tokenPrefix({
	css: readFileSync(require.resolve('bootstrap/dist/css/bootstrap.css'), 'utf8'),
	scripts: readdirSync(scripts, { recursive: true, encoding: 'utf8' })
		.filter((file) => file.endsWith('.js'))
		.map((file) => readFileSync(join(scripts, file), 'utf8')),
});
