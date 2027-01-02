import { drawMark, marks, markSize } from './marks.ts';
import type { Inks, Size } from './plate.ts';
import { drawVignette, vignettes, vignetteSize } from './vignettes.ts';

const sizes: Size[] = ['large', 'small'];

const pair = (palette: string, token: string) => {
	const found = palette.match(new RegExp(`--vt-${token}: light-dark\\((#\\w+), (#\\w+)\\)`));
	if (!found) throw new Error(`_palette.scss needs --vt-${token} as a light and a dark hex`);
	return { light: found[1], dark: found[2] };
};

const kebab = (name: string) => name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`);

const file = (drawing: string, box: number) =>
	`<svg xmlns="http://www.w3.org/2000/svg" width="${box}" height="${box}" viewBox="0 0 ${box} ${box}">${drawing}</svg>\n`;

export const artFiles = (palette: string): Map<string, string> => {
	const [ink, mark] = [pair(palette, 'engrave'), pair(palette, 'paper-mark')];
	const families = [
		{ folder: 'marks', names: Object.keys(marks), box: markSize, draw: drawMark },
		{ folder: 'vignettes', names: Object.keys(vignettes), box: vignetteSize, draw: drawVignette },
	];
	const files = new Map<string, string>();
	for (const { folder, names, box, draw } of families) {
		for (const name of names) {
			for (const size of sizes) {
				const plain = file(draw(name, size, { ink: 'INK', mark: 'MARK' } satisfies Inks), box);
				for (const mode of ['light', 'dark'] as const) {
					files.set(`${folder}/${mode}/${kebab(name)}${size === 'small' ? '-small' : ''}.svg`, plain.replaceAll('INK', ink[mode]).replaceAll('MARK', mark[mode]));
				}
			}
		}
	}
	return files;
};
