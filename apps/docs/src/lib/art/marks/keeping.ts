import { arc, box, close, oval, poly, sample, spin, spline, stroke, type Line } from '../geometry.ts';
import { strip, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { band, leaf } from '../props.ts';

export const keeping = {
	archive: (p: Plate) => {
		const crate = box(7, 18, 34, 26, 1.5);
		p.body(crate);
		p.tone(p.fence(crate));
		const lid = box(3.5, 7, 41, 12, 2.5);
		p.body(lid);
		p.fence(lid);
		const label = box(16, 26, 16, 9, 1.5);
		p.cover(label);
		p.markSolid(label);
	},

	backup: (p: Plate) => {
		const safe = box(3.5, 3.5, 41, 41, 6);
		p.body(safe);
		p.fence(safe);
		p.body(oval(24, 24, 15.5));
		if (p.cut.large) p.fine(oval(24, 24, 13.9), twist(24, 24, 11, 2.2, 14, 3));
		const reach = p.cut.large ? 7.4 : 9;
		p.mark(...[30, 90, 150].map((lean) => spin(stroke([24 - reach, 24], [24 + reach, 24]), lean, 24, 24)));
		p.markSolid(oval(24, 24, 2.8));
		if (p.cut.large) p.solid(...[[9.6, 9.6], [38.4, 9.6], [9.6, 38.4], [38.4, 38.4]].map(([x, y]) => oval(x, y, 1)));
	},

	bringIn: (p: Plate) => {
		const strands = p.cut.large ? 9 : 5;
		p.line(Array.from({ length: strands }, (_, i) => {
			const u = (i / (strands - 1)) * 2 - 1;
			return sample((t) => [24 + u * 19 * (1 - t * t * (3 - 2 * t)) + u * 1.5, 4 + 20 * t], 0, 1, 20);
		}));
		const tray = poly([5, 27], [14, 27], [17, 33], [31, 33], [34, 27], [43, 27], [43, 43], [5, 43]);
		p.body(tray);
		p.tone(tray);
		const dart = poly([18, 21], [30, 21], [24, 29]);
		p.cover(dart);
		p.markSolid(dart);
	},

	takeOut: (p: Plate) => {
		const strands = p.cut.large ? 9 : 5;
		p.line(Array.from({ length: strands }, (_, i) => {
			const u = (i / (strands - 1)) * 2 - 1;
			return sample((t) => [24 + u * 19 * (1 - t * t * (3 - 2 * t)) + u * 1.5, 9 + 23 * t], 0, 1, 20);
		}));
		const tray = poly([5, 27], [14, 27], [17, 33], [31, 33], [34, 27], [43, 27], [43, 43], [5, 43]);
		p.body(tray);
		p.tone(tray);
		const dart = poly([17, 12], [31, 12], [24, 3]);
		p.cover(dart);
		p.markSolid(dart);
	},

	offline: (p: Plate) => {
		p.fine(...(p.cut.large ? [[21.5, 5], [17.5, 2.8]] : [[21, 5]]).map(([rx, ry]) => oval(24, 39, rx, ry)));
		const sand = close([...arc(24, 39, 14, 180, 360, 9), ...arc(24, 39, 14, 0, 180, 2)]);
		p.body(sand);
		p.shade(sand, 3.5);
		const trunk = spline([[21, 31], [22.5, 23], [27, 14]]);
		p.body(strip(trunk, (t) => 1.9 - t * 0.7));
		for (const [angle, length, bend] of [[168, 18, -4], [12, 17, 4], [205, 14, -4], [-28, 13, 4], [128, 13, -2.5], [56, 12, 2.5]]) leaf(p, 27, 13.5, length, angle, p.cut.large ? 2.3 : 2, { bend, marked: true });
	},

	actualBudget: (p: Plate) => {
		const ring = (x: number, from = 0, to = 360) => arc(x, 24, 11, from, to);
		const half = p.cut.large ? 3.7 : 2.6;
		const woven = (spine: Line, waves: number) => (p.cut.large ? weave(spine, half - 1.1, waves, 2) : []);
		band(p, ring(15.6), half, { lines: woven(ring(15.6), 12) });
		band(p, ring(32.4), half, { marked: true, lines: p.cut.large ? [ring(32.4)] : [] });
		const over = ring(15.6, 15, 75);
		band(p, over, half, { lines: woven(over, 2) });
	},

	privacy: (p: Plate) => {
		const shackle: Line = [[15, 24], ...arc(24, 14.5, 9, 180, 360), [33, 24]];
		band(p, shackle, 2.2, { lines: p.cut.large ? [shackle] : [] });
		const body = box(6, 20.5, 36, 23, 4);
		p.body(body);
		const inner = p.fence(body);
		if (p.cut.large) p.shade(inner, 6);
		const hole = close([...arc(24, 30, 3.2, 120, 420), [26.2, 37.5], [21.8, 37.5]]);
		p.cover(hole);
		p.markSolid(hole);
	},
};
