import { keeping } from './vignettes/keeping.ts';
import { money } from './vignettes/money.ts';
import { scenes } from './vignettes/scenes.ts';
import { seasons } from './vignettes/seasons.ts';
import { seeing } from './vignettes/seeing.ts';
import { plate, print, type Cut, type Inks, type Plate, type Size } from './plate.ts';

export const vignetteSize = 240;

const cuts: Record<Size, Cut> = {
	small: { large: false, rim: 4, line: 2.9, fine: 2, gap: 8.4, halo: 3.4 },
	large: { large: true, rim: 2.2, line: 1.5, fine: 0.95, gap: 4, halo: 2 },
};

export const vignetteGroups = { money, seeing, keeping, seasons, scenes };

export const vignettes: Record<string, (p: Plate) => void> = Object.assign({}, ...Object.values(vignetteGroups));

export const drawVignette = (name: string, size: Size, inks?: Inks) => {
	const draw = vignettes[name];
	if (!draw) throw new Error(`There is no vignette called ${name}`);
	const p = plate(cuts[size]);
	draw(p);
	return print(p, inks, 10);
};
