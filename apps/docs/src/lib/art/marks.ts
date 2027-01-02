import { keeping } from './marks/keeping.ts';
import { money } from './marks/money.ts';
import { motifs } from './marks/motifs.ts';
import { seasons } from './marks/seasons.ts';
import { seeing } from './marks/seeing.ts';
import { plate, print, type Cut, type Inks, type Plate, type Size } from './plate.ts';

export const markSize = 48;

const cuts: Record<Size, Cut> = {
	small: { large: false, rim: 2.6, line: 2, fine: 1.5, gap: 4.3, halo: 1.9 },
	large: { large: true, rim: 1.6, line: 1.15, fine: 0.72, gap: 2.1, halo: 1.1 },
};

export const markGroups = { money, seeing, keeping, seasons, motifs };

export const marks: Record<string, (p: Plate) => void> = Object.assign({}, ...Object.values(markGroups));

export const drawMark = (name: string, size: Size, inks?: Inks) => {
	const draw = marks[name];
	if (!draw) throw new Error(`There is no mark called ${name}`);
	const p = plate(cuts[size]);
	draw(p);
	return print(p, inks);
};
