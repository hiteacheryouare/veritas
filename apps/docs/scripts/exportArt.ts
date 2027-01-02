import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { artFiles } from '../src/lib/art/exports.ts';

const out = fileURLToPath(new URL('../../../design/art/', import.meta.url));
const files = artFiles(readFileSync(new URL('../src/styles/_palette.scss', import.meta.url), 'utf8'));

for (const family of ['marks', 'vignettes']) rmSync(`${out}${family}`, { recursive: true, force: true });
for (const [name, svg] of files) {
	mkdirSync(dirname(out + name), { recursive: true });
	writeFileSync(out + name, svg);
}
process.stdout.write(`${files.size} files in design/art\n`);
