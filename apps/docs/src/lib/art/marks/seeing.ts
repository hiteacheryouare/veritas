import { box, oval, poly, sample, spin, spline, stroke, within, type Line } from '../geometry.ts';
import { lathework, rings, rose, spokes, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { band, bow, slice } from '../props.ts';

export const seeing = {
	report: (p: Plate) => {
		const bars = p.cut.large ? [[6, 14], [16, 22], [26, 18], [36, 30]] : [[6, 14], [20, 21], [34, 30]];
		const width = p.cut.large ? 7 : 8.5;
		bars.forEach(([x, height], i) => {
			const bar = box(x, 42 - height, width, height, 1);
			p.body(bar);
			if (p.cut.large) p.tone(bar, [0, 45, 90, -45][i], [2.7, 2.7, 2.3, 2.7][i]);
		});
		p.rim(stroke([3, 42], [45, 42]));
		p.mark(spline([[5, 22], [16, 13], [27, 16], [43, 5]]));
	},

	statement: (p: Plate) => {
		p.body(poly([9, 4], [31, 4], [40, 13], [40, 44], [9, 44]));
		p.line(stroke([31, 4], [31, 13], [40, 13]));
		if (p.cut.large) p.fine(stroke([28.6, 6.1], [11.1, 6.1], [11.1, 41.9], [37.9, 41.9], [37.9, 15.5]));
		const rows = p.cut.large ? [12, 16.5, 21, 25.5] : [15, 23];
		p.fine(rows.map((y) => stroke([14, y], [24, y])), rows.filter((y) => y > 14 || !p.cut.large).map((y) => stroke([29.5, y + (y < 16 ? 2 : 0)], [35, y + (y < 16 ? 2 : 0)])));
		p.mark(stroke([p.cut.large ? 26 : 14, 33], [35, 33]), stroke([p.cut.large ? 26 : 14, p.cut.large ? 37 : 38.5], [35, p.cut.large ? 37 : 38.5]));
	},

	forecast: (p: Plate) => {
		const strands = p.cut.large ? 11 : 5;
		const course = (end: number): Line => sample((t) => [14 + 31 * t, 28 + (end - 28) * t * t * (2.2 - 1.2 * t)], 0, 1, 24);
		const ends = Array.from({ length: strands }, (_, i) => 4 + (i * 39) / (strands - 1));
		p.fine(ends.slice(1, -1).filter((_, i) => i !== Math.floor((strands - 2) / 2) - (p.cut.large ? 2 : 1)).map(course));
		p.rim(course(ends[0]), course(ends.at(-1)!));
		p.rim(spline([[3, 34], [7, 30], [10, 31], [14, 28]]));
		const likely = course(ends[Math.floor((strands - 2) / 2) - (p.cut.large ? 1 : 0)]);
		p.mark(likely);
	},

	taxes: (p: Plate) => {
		const [from, to] = [-68, 8];
		p.body(slice(22, 26, 0, 18, to, 360 + from));
		if (p.cut.large) p.fine(...rings(22, 26, 3.4, 15.4, 3).map((ring) => within(slice(22, 26, 0, 17, to + 3, 357 + from), [ring])));
		const cutOut = slice(26, 20.5, 0, 18, from, to);
		p.markBody(cutOut);
		if (p.cut.large) p.markFine(within(cutOut, rings(26, 20.5, 3.4, 15.4, 3)));
	},

	fiscalYear: (p: Plate) => {
		const inner = p.cut.large ? 12 : 11;
		p.rim(oval(24, 24, 20));
		p.rim(oval(24, 24, inner));
		const months = Array.from({ length: 12 }, (_, i) => -90 + i * 30);
		p.fine(spokes(24, 24, inner, 20, 12).filter((_, i) => p.cut.large || i % 2 === 1));
		if (p.cut.large) p.fine(rose(24, 24, 9, 12, 0.3));
		const start = p.cut.large ? slice(24, 24, inner, 20, months[9], months[9] + 30) : slice(24, 24, inner, 20, months[9], months[9] + 60);
		p.cover(start);
		p.markSolid(start);
	},

	wrapped: (p: Plate) => {
		p.body(oval(24, 28, 16.5));
		if (p.cut.large) p.fine(oval(24, 28, 14.6), lathework(24, 28, { inner: 4, outer: 13.2, lobes: 12, waves: 1, step: 6, swell: 3 }));
		for (const spine of [stroke([24, 11.5], [24, 44.5]), stroke([7.5, 28], [40.5, 28])]) band(p, spine, 2.4);
		p.cover(box(21.6, 25.6, 4.8, 4.8), 0);
		p.rim(oval(24, 28, 16.5));
		bow(p, 24, 11.5, 10);
	},

	magicMoney: (p: Plate) => {
		const rays = p.cut.large ? 9 : 3;
		p.fine(Array.from({ length: rays }, (_, i) => {
			const u = (i / (rays - 1)) * 2 - 1;
			return stroke([24 + u * 12, 24], [24 + u * 17, 13 + Math.abs(u) * 3]);
		}));
		const crown = poly([10.5, 25], [37.5, 25], [34, 44.5], [14, 44.5]);
		p.body(crown);
		p.shade(crown, 7);
		const ribbon = poly([11.2, 29], [36.8, 29], [35.9, 34], [12.1, 34]);
		p.body(ribbon);
		if (p.cut.large) p.fine(weave([[12.5, 31.5], [35.5, 31.5]], 1.5, 6, 2));
		p.body(oval(24, 25, 20.5, 4.6));
		p.fine(oval(24, 25, 14, 2.2));
		const rising = oval(24, 10.5, 7);
		p.cover(rising);
		if (!p.cut.large) p.markSolid(rising);
		else {
			p.mark(rising);
			p.markSolid(rose(24, 10.5, 5.2, 8, 0.3));
		}
	},

	suggestion: (p: Plate) => {
		const note = (line: Line) => spin(line, -7, 24, 24);
		const sheet = note(poly([7, 8], [41, 8], [41, 32], [30, 43], [7, 43]));
		p.body(sheet);
		if (p.cut.large) p.fence(sheet);
		const fold = note(poly([41, 32], [30, 32], [30, 43]));
		p.body(fold);
		const rows = p.cut.large ? [17, 21, 25, 29, 33] : [21, 28];
		p.fine(rows.map((y, i) => note(stroke([12.5, y], [i > 2 ? 24 : 35, y]))));
		const pin = oval(23, 7, 4.2);
		p.cover(pin);
		p.markSolid(pin);
	},

	coin: (p: Plate) => {
		p.body(oval(24, 24, 20.5));
		if (p.cut.large) p.line(spokes(24, 24, 17.8, 18.8, 48));
		p.fine(oval(24, 24, 16.4));
		if (p.cut.large) p.fine(lathework(24, 24, { inner: 6.5, outer: 15, lobes: 12, waves: 1, step: 6, swell: 3 }));
		p.markSolid(rose(24, 24, p.cut.large ? 4.4 : 9, 6, 0.4));
	},
};
