import { arc, box, close, flip, grow, oval, poly, spin, spline, stroke, within, type Line } from '../geometry.ts';
import { beside, lathework, rose, ruled, strip, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { coin, coinStack, leaf } from '../props.ts';
import { bird, cloud, ground, medal, ripples, sea, sky, waves } from '../scenery.ts';

export const keeping = {
	theVault: (p: Plate) => {
		const wall = box(16, 18, 208, 180, 4);
		p.body(wall);
		p.fine(ruled(wall, p.cut.gap * 1.1));
		p.cover(oval(120, 108, 84));
		p.rim(oval(120, 108, 84));
		p.fine(oval(120, 108, 80));
		p.fine(twist(120, 108, 72, 6, 30, p.cut.large ? 4 : 2));
		p.line(oval(120, 108, 64));
		const bolts = Array.from({ length: 12 }, (_, i) => arc(120, 108, 57, i * 30 + 15, i * 30 + 16)[0]);
		p.line(bolts.map(([x, y]) => oval(x, y, 3.6)));
		p.rim(oval(120, 108, 50));
		p.fine(lathework(120, 108, { inner: 27, outer: 47, lobes: 18, waves: 1, step: p.cut.large ? 6 : 9, swell: 5 }));
		const spoke = (lean: number) => spin(box(117, 66, 6, 84, 3), lean, 120, 108);
		for (const lean of [0, 60, 120]) p.cover(spoke(lean));
		for (const lean of [0, 60, 120]) p.mark(...[-1, 1].map((side) => spin(stroke([120, 108 + side * 12], [120, 108 + side * 38]), lean, 120, 108)));
		for (const lean of [0, 60, 120, 180, 240, 300]) p.markSolid(spin(oval(120, 68, 5), lean, 120, 108));
		p.cover(oval(120, 108, 13));
		p.mark(oval(120, 108, 12));
		p.markSolid(oval(120, 108, 5));
		for (const y of [64, 138]) p.body(box(22, y, 24, 18, 3));
		ground(p);
	},

	theShelves: (p: Plate) => {
		const frame = box(24, 16, 192, 182, 3);
		p.body(frame);
		p.tone(frame, 90, p.cut.gap * 1.2);
		for (const y of [30, 92, 154]) p.cover(box(34, y - 4, 172, y === 154 ? 40 : 54), 0);
		const shelf = (y: number) => p.body(box(24, y, 192, 7, 1));
		const crate = (x: number, y: number, marked = false) => {
			p.body(box(x + 3, y + 10, 46, 32, 1));
			p.tone(box(x + 3, y + 10, 46, 32, 1));
			p.body(box(x, y, 52, 12, 2));
			const label = box(x + 15, y + 19, 22, 13, 1.5);
			p.cover(label);
			if (marked) p.markSolid(label);
			else p.line(label);
		};
		crate(38, 38);
		crate(94, 38);
		const books = (x: number, y: number, sizes: [number, number][]) => sizes.reduce((at, [width, height], i) => {
			const spine = box(at, y - height, width, height, 1.5);
			p.body(spine);
			p.fine(...[0.14, 0.22, 0.78, 0.86].map((t) => stroke([at, y - height * (1 - t)], [at + width, y - height * (1 - t)])));
			if (i % 2 === 1) p.tone(box(at, y - height * 0.74, width, height * 0.48), 90, p.cut.gap * 0.8);
			return at + width;
		}, x);
		books(152, 80, [[14, 42], [11, 46], [13, 38], [12, 44]]);
		shelf(80);
		books(38, 142, [[15, 44], [12, 38], [16, 46], [11, 40], [13, 44]]);
		crate(112, 100, true);
		const fallen = spin(box(172, 98, 12, 44, 1.5), 14, 184, 142);
		p.body(fallen);
		shelf(142);
		p.body(box(38, 158, 74, 32, 2));
		p.fine(weave([[42, 174], [108, 174]], 11, 3, p.cut.large ? 6 : 3));
		coinStack(p, 140, 190, 17, p.cut.large ? 3 : 1, 8);
		coinStack(p, 178, 190, 17, p.cut.large ? 2 : 1, 8);
		shelf(190);
		ground(p);
	},

	theFreighter: (p: Plate) => {
		sky(p);
		cloud(p, 62, 66, 54);
		bird(p, 108, 44, 10);
		bird(p, 126, 54, 7);
		sea(p, 176);
		const crates: [number, number, number][] = [[44, 124, 0], [78, 124, 45], [112, 124, 90], [60, 98, 90], [94, 98, 0]];
		crates.forEach(([x, y, lean], i) => {
			const crate = box(x, y, 33, 26, 1);
			if (i === 4) {
				p.markBody(crate);
				p.markFine(grow(crate, -p.cut.gap), ruled(grow(crate, -p.cut.gap), p.cut.gap * 0.7));
				return;
			}
			p.body(crate);
			p.tone(p.fence(crate), lean);
		});
		p.body(box(164, 74, 14, 26, 1));
		p.fine(...[80, 86].map((y) => stroke([164, y], [178, y])));
		p.fine(...[0, 1, 2].slice(0, p.cut.large ? 3 : 2).map((i) => spline([[170 + i * 3, 70], [162 + i * 3, 56], [176 + i * 4, 42], [170 + i * 6, 26]])));
		const bridge = box(152, 98, 42, 52, 1);
		p.body(bridge);
		p.line(...[158, 170, 182].map((x) => box(x, 106, 7, 8, 1)));
		p.fine(stroke([152, 122], [194, 122]), stroke([152, 128], [194, 128]));
		const hull = close([[20, 150], [212, 150], ...spline([[212, 150], [204, 172], [192, 192]]), [48, 192], ...spline([[48, 192], [32, 176], [20, 150]])]);
		p.cover(hull);
		p.fine(ruled(hull, p.cut.gap));
		p.rim(stroke([192, 192], [204, 172], [212, 150], [20, 150], [32, 176], [48, 192]));
		p.cover(box(20, 184, 200, 40), 0);
		p.fine(...Array.from({ length: p.cut.large ? 6 : 3 }, (_, i) => waves(26 + i * 7, 214 - i * 9, 186 + i * p.cut.gap * 1.3, 1.6, 36 + i * 3)));
	},

	sharedPages: (p: Plate) => {
		ripples(p, 120, 112, 24);
		const flow = spline([[50, 150], [64, 76], [120, 48], [176, 76], [190, 150]], false, 16);
		const wide = (t: number) => 8 + 8 * Math.sin(t * Math.PI);
		p.cover(strip(flow, wide));
		p.fine(weave(flow, wide, 6, p.cut.large ? 7 : 3));
		p.line(beside(flow, wide), beside(flow, (t) => -wide(t)));
		const book = (x: number) => {
			for (let i = p.cut.large ? 3 : 1; i >= 0; i--) {
				const by = i * (p.cut.large ? 2.6 : 5);
				const page = close([...spline([[x, 140], [x - 22, 130], [x - 48, 136]]), ...spline([[x - 52, 192 + by], [x - 24, 186 + by], [x, 196 + by]])]);
				for (const side of [page, flip(page, x)]) p.body(side);
			}
			const rows = p.cut.large ? 8 : 3;
			p.fine(...Array.from({ length: rows }, (_, i) => {
				const y = 146 + (i * 38) / (rows - 1 || 1);
				const row = spline([[x - 44, y - 2], [x - 24, y - 5], [x - 6, y + 2]]);
				return [row, flip(row, x)];
			}));
		};
		book(64);
		book(176);
		ground(p, 208);
		coin(p, 120, 48, 21, true);
	},

	theIsland: (p: Plate) => {
		sky(p);
		const sun = oval(168, 74, 22);
		p.cover(sun, p.cut.gap);
		p.rim(sun);
		p.fine(twist(168, 74, 14, 4.5, 9, 3));
		bird(p, 58, 66, 11);
		bird(p, 42, 78, 7);
		sea(p, 164);
		const sand = close([...spline([[44, 184], [72, 168], [112, 158], [156, 166], [190, 184]]), ...arc(117, 184, 73, 0, 180, 8)]);
		p.body(sand);
		p.shade(sand, 12);
		for (const [from, to, bend, high] of [[104, 118, 8, 74], [120, 150, 6, 104]]) {
			const trunk = spline([[from, 168], [(from + to) / 2 - bend, (168 + high) / 2 + 10], [to, high]]);
			const shape = strip(trunk, (t) => 5 - 2 * t);
			p.body(shape);
			if (p.cut.large) p.fine(...Array.from({ length: 12 }, (_, i) => within(shape, [stroke([trunk[i + 2][0] - 8, trunk[i + 2][1] + 2], [trunk[i + 2][0] + 8, trunk[i + 2][1] - 2])])));
			for (const [angle, length, sag] of [[170, 42, -11], [12, 40, 11], [200, 34, -10], [-24, 32, 10], [130, 30, -5], [54, 28, 5], [-88, 22, 3]]) {
				leaf(p, to, high, high < 100 ? length : length * 0.72, angle, high < 100 ? 5.6 : 4.4, { bend: high < 100 ? sag : sag * 0.7, marked: true });
			}
		}
		p.fine(...[0, 1].map((i) => arc(117, 190 + i * p.cut.gap * 1.4, 84 + i * 8, 8, 172, 10)));
	},

	theKey: (p: Plate) => {
		medal(p);
		const lean = (line: Line) => spin(line, -45, 120, 112);
		p.body(lean(poly([92, 105], [214, 105], [214, 140], [200, 140], [200, 130], [188, 130], [188, 146], [174, 146], [174, 119], [92, 119])));
		p.fine(lean(stroke([110, 109 + p.cut.gap * 0.5], [208, 109 + p.cut.gap * 0.5])));
		p.body(lean(box(104, 100, 9, 24, 2)));
		p.body(lean(box(117, 102, 6, 20, 2)));
		const head = lean(oval(58, 112, 42));
		p.body(head);
		const [x, y] = lean([[58, 112]])[0];
		p.fine(oval(x, y, 38.5), twist(x, y, 31, 5.4, 18, p.cut.large ? 4 : 2), oval(x, y, 23.5));
		p.line(oval(x, y, 20));
		p.markSolid(rose(x, y, 15, 8, 0.45));
	},
};
