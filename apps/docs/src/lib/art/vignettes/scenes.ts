import { arc, box, close, flip, grow, oval, poly, sample, shift, spin, spline, stroke, turned, within, type Line } from '../geometry.ts';
import { marks } from '../marks.ts';
import { turn, type Point } from '../path.ts';
import { beside, ruled, spokes, strip, twist, weave } from '../patterns.ts';
import { placed, type Plate } from '../plate.ts';
import { band, leaf } from '../props.ts';
import { bird, cloud, floor, ground, medal, night, pine, ridge, sea, sky, wreath } from '../scenery.ts';

export const scenes = {
	lamplight: (p: Plate) => {
		night(p);
		const pool = poly([104, 96], [172, 84], [214, 178], [70, 178]);
		p.cover(pool, 0);
		p.fine(within(pool, spokes(134, 62, 34, 150, p.cut.large ? 72 : 30)));
		p.body(box(10, 178, 220, 12, 2));
		p.fine(stroke([16, 184], [224, 184]));
		p.body(box(26, 190, 10, 30));
		p.body(box(204, 190, 10, 30));
		const arm = [stroke([48, 172], [36, 108]), stroke([36, 108], [98, 56])];
		for (const spine of arm) p.body(strip(spine, 3.2));
		p.body(oval(36, 108, 7));
		p.body(close(arc(48, 178, 30, 180, 360, 12)));
		const shade = close([[104, 46], [126, 40], ...spline([[126, 40], [156, 60], [174, 86]]), [100, 100], ...spline([[100, 100], [96, 76], [104, 46]])]);
		p.markBody(shade);
		p.markFine(...[0.3, 0.55, 0.8].map((t) => spline([[104 + 22 * t, 46 - 6 * t], [98 + 50 * t, 74 - 12 * t], [100 + 74 * t, 100 - 14 * t]])));
		const book = close([...spline([[142, 168], [116, 158], [84, 164]]), [82, 176], [142, 178]]);
		for (const side of [book, flip(book, 142)]) {
			p.body(side);
			p.fine(ruled(side, p.cut.gap * 0.8));
		}
	},

	hourglass: (p: Plate) => {
		medal(p);
		ground(p, 212);
		const glass = turned(120, [[46, 38], [46, 56], [34, 82], [6, 116], [34, 150], [46, 176], [46, 196]]);
		p.body(glass);
		const upper = within(glass, [stroke([0, 74], [240, 74])])[0];
		const level = spline([[upper[0][0], 74], [120, 80], [upper[1][0], 74]]);
		const side = glass.filter(([x, y]) => x > 120 && y > 74 && y < 116);
		p.fine(ruled(close([...level, ...side, ...flip(side, 120).toReversed()]), p.cut.gap * 0.62));
		p.line(level);
		p.line(stroke([120, 112], [120, 162]));
		const heap = close(spline([[80, 192], [100, 180], [120, 158], [140, 180], [160, 192]]));
		p.markSolid(heap);
		for (const x of [64, 176]) {
			const post = turned(x, [[3, 36], [5, 60], [3, 84], [6, 116], [3, 150], [5, 174], [3, 198]]);
			p.body(post);
		}
		for (const y of [24, 196]) {
			const cap = box(50, y, 140, 15, 4);
			p.cover(cap, 0);
			p.rim(cap);
			p.fine(weave([[55, y + 7.5], [185, y + 7.5]], 4.6, 10, 3));
		}
		p.fine(arc(120, 64, 37, 150, 200), arc(120, 172, 38, 160, 205));
	},

	trueNorth: (p: Plate) => {
		p.body(oval(120, 112, 98));
		p.line(spokes(120, 112, 88, 94, p.cut.large ? 72 : 36));
		p.fine(oval(120, 112, 85));
		p.fine(twist(120, 112, 77, 6, 32, p.cut.large ? 4 : 2), oval(120, 112, 69));
		const points = (length: number, wide: number, lean: number) => {
			for (let i = 0; i < 4; i++) {
				const turnBy = (line: Line) => spin(line, lean + i * 90, 120, 112);
				const [lit, dark] = [turnBy(poly([120, 112], [120 - wide, 112 - wide], [120, 112 - length])), turnBy(poly([120, 112], [120 + wide, 112 - wide], [120, 112 - length]))];
				p.body(lit);
				p.body(dark);
				p.fine(ruled(dark, p.cut.gap * 0.7, { lean: lean + i * 90 }));
			}
		};
		points(50, 11, 45);
		points(66, 13, 0);
		const needle = (line: Line) => spin(line, 28, 120, 112);
		p.cover(needle(poly([109, 112], [120, 48], [131, 112], [120, 176])));
		p.body(needle(poly([109, 112], [131, 112], [120, 176])));
		p.markSolid(needle(poly([109, 110], [131, 110], [120, 46])));
	},

	keepingWatch: (p: Plate) => {
		night(p);
		for (const side of [-1, 1]) {
			const beam = poly([120, 62], [120 + side * 112, 26], [120 + side * 112, 98]);
			p.cover(beam, 0);
			p.fine(Array.from({ length: p.cut.large ? 8 : 4 }, (_, i) => stroke([120 + side * 20, 62], [120 + side * 106, 32 + (i * 60) / (p.cut.large ? 7 : 3)])));
		}
		sea(p, 168);
		const rock = poly([60, 190], [72, 172], [94, 166], [106, 156], [142, 158], [152, 170], [176, 176], [188, 192]);
		p.body(rock);
		p.shade(rock, 16, 60);
		const tower = poly([103, 78], [137, 78], [147, 164], [93, 164]);
		p.body(tower);
		for (const [top, bottom] of [[94, 112], [130, 148]]) p.fine(within(tower, ruled(box(80, top, 80, bottom - top), p.cut.gap * 0.5)));
		p.shade(tower, 9, 0);
		p.body(close([...arc(120, 164, 6, 180, 360, 12)]));
		p.body(box(96, 72, 48, 7, 2));
		p.body(box(105, 48, 30, 25));
		p.fine(...[112, 128].map((x) => stroke([x, 48], [x, 72])));
		p.body(close(arc(120, 48, 19, 180, 360, 16)));
		p.rim(stroke([120, 32], [120, 22]));
		p.cover(oval(120, 60, 8), 1);
		p.markSolid(oval(120, 60, 7.5));
	},

	busyHive: (p: Plate) => {
		sky(p);
		ground(p);
		p.body(box(52, 184, 136, 8, 2));
		for (const x of [64, 168]) p.body(box(x, 192, 9, 8));
		const tiers = p.cut.large ? 9 : 5;
		const height = 132 / tiers;
		for (let i = 0; i < tiers; i++) {
			const half = 60 * Math.sqrt(1 - (1 - (i + 0.9) / tiers) ** 2 * 0.9);
			const tier = box(120 - half, 52 + i * height, half * 2, height, height / 2);
			p.body(tier);
			p.fine(ruled(grow(tier, -p.cut.gap * 0.4), p.cut.gap * 1.1, { lean: 62 }));
		}
		const mouth = close(arc(120, 184, 15, 180, 360, 21));
		p.cover(mouth);
		p.markSolid(mouth);
		const bee = (x: number, y: number, lean: number) => {
			const at = (line: Line) => spin(shift(line, x, y), lean, x, y);
			for (const tilt of [-24, 20]) p.body(at(spin(oval(1, -9, 4.4, 7.5), tilt, 0, 0)));
			const belly = at(oval(0, 0, 10, 6.4));
			p.body(belly);
			p.solid(...[-2.5, 3].map((dx) => at(box(dx - 1.3, -5, 2.6, 10, 1))));
			p.solid(at(oval(-10.4, -0.5, 2.6)));
		};
		bee(44, 96, 12);
		bee(196, 76, -18);
		bee(190, 148, 20);
	},

	fromAnAcorn: (p: Plate) => {
		sky(p);
		ridge(p, [[10, 186], [80, 176], [150, 186], [230, 172]], floor, { contours: 3 });
		ground(p);
		const by = 3.5;
		marks.oak(placed(p, 150 - 24 * by, floor - 44 * by, by));
		p.rim(spline([[80, floor], [79, 180], [81, 158]]));
		leaf(p, 79.5, 172, 21, -150, 6, { bend: 3 });
		leaf(p, 80.5, 164, 26, -40, 6.5, { bend: -4 });
		marks.acorn(placed(p, 30 - 24 * 0.95, floor - 45 * 0.95, 0.95, true));
	},

	aboveItAll: (p: Plate) => {
		sky(p);
		cloud(p, 58, 130, 60);
		cloud(p, 190, 84, 48);
		ridge(p, [[10, 186], [64, 170], [124, 188], [186, 166], [230, 184]]);
		ground(p);
		pine(p, 42, floor, 30);
		pine(p, 200, floor, 36);
		const globe = turned(120, [[0, 16], [34, 22], [56, 54], [46, 92], [22, 122], [0, 124]]);
		p.line(stroke([100, 122], [108, 142]), stroke([140, 122], [132, 142]));
		p.body(globe);
		const gores = [0.3, 0.62, 0.86];
		for (const u of gores) for (const side of [-1, 1]) p.line(spline([[120 + side * 6 * u, 16.5], [120 + side * 34 * u, 24], [120 + side * 56 * u, 54], [120 + side * 46 * u, 92], [120 + side * 22 * u, 122]]));
		p.cover(strip([[62, 62], [178, 62]], 9), 0);
		const belt = within(globe, [stroke([0, 53], [240, 53]), stroke([0, 71], [240, 71])]);
		p.line(belt);
		p.fine(within(globe, weave([[62, 62], [178, 62]], 7.6, 9, p.cut.large ? 4 : 2)));
		p.rim(globe);
		p.fine(...[-1, 1].map((side) => within(globe, ruled(box(side < 0 ? 62 : 142, 80, 36, 40), p.cut.gap * 0.8))));
		const basket = box(105, 140, 30, 22, 3);
		p.cover(basket);
		p.markSolid(basket);
		bird(p, 40, 74, 9);
	},

	crossroads: (p: Plate) => {
		sky(p);
		cloud(p, 66, 58, 46);
		ridge(p, [[10, 160], [60, 138], [120, 158], [180, 134], [230, 158]]);
		ridge(p, [[10, 172], [90, 160], [160, 170], [230, 160]], floor, { contours: 4 });
		for (const side of [-1, 1]) {
			const road = spline([[120 + side * 2, 212], [120 + side * 34, 196], [120 + side * 100, 189]]);
			p.cover(strip(road, (t) => 13 - 10 * t), 0);
			p.line(beside(road, (t) => 13 - 10 * t), beside(road, (t) => -13 + 10 * t));
		}
		const post = box(114, 30, 12, 172, 2);
		p.body(post);
		p.shade(post, 5, 0);
		const right = poly([78, 48], [188, 48], [208, 64], [188, 80], [78, 80]);
		p.markBody(right);
		p.markFine(ruled(grow(right, -p.cut.gap), p.cut.gap));
		p.markFine(grow(right, -p.cut.gap));
		const left = poly([162, 92], [56, 92], [36, 108], [56, 124], [162, 124]);
		p.body(left);
		p.tone(p.fence(left));
		p.body(oval(120, 28, 8));
		ground(p, 212, 84);
	},

	marketDay: (p: Plate) => {
		wreath(p);
		ground(p);
		band(p, arc(120, 112, 62, 180, 360, 76), 4.5, { lines: p.cut.large ? weave(arc(120, 112, 62, 180, 360, 76), 3, 14, 2) : [] });
		const loaf = spin(box(138, 44, 24, 84, 12), 18, 150, 90);
		p.body(loaf);
		p.fine(...[58, 72, 86].map((y) => spin(stroke([143, y + 6], [157, y - 2]), 18, 150, 90)));
		for (const [lean, length] of [[-112, 62], [-98, 74], [-84, 64]]) leaf(p, 88, 124, length, lean, 10, { bend: 5 });
		const apple = close(arc(118, 96, 20, 131, 409));
		p.cover(apple);
		p.rim(stroke([118, 77], [121, 67]));
		const wicker = poly([42, 118], [198, 118], [180, floor], [60, floor]);
		p.cover(wicker);
		p.markSolid(grow(apple, -1));
		const rows = p.cut.large ? 7 : 3;
		p.fine(...Array.from({ length: rows }, (_, i) => {
			const y = 128 + ((i + 0.5) * 66) / rows;
			return within(wicker, weave([[36, y], [204, y]], 33 / rows, p.cut.large ? 12 : 6, p.cut.large ? 3 : 2));
		}));
		p.rim(wicker);
		const rimBand = box(34, 112, 172, 16, 8);
		p.cover(rimBand, 0);
		p.rim(rimBand);
		p.fine(weave([[40, 120], [200, 120]], 5, 12, 3));
	},

	openDoor: (p: Plate) => {
		medal(p, 120, 104, 92);
		ground(p);
		const frame = box(68, 30, 104, floor - 30);
		p.body(frame);
		p.fence(frame);
		const inside = box(80, 42, 80, floor - 42);
		p.cover(inside, 0);
		p.rim(stroke([80, floor], [80, 42], [160, 42], [160, floor]));
		const beyond = box(118, 46, 38, floor - 50);
		p.markBody(beyond);
		p.markFine(within(grow(beyond, -p.cut.gap * 0.5), spokes(137, 150, p.cut.gap * 3, 160, p.cut.large ? 56 : 24)));
		p.markSolid(oval(137, 150, p.cut.gap * 1.7));
		const panel = poly([80, 42], [114, 54], [114, 212], [80, floor]);
		p.cover(panel, 0.5);
		p.rim(panel);
		for (const [top, bottom] of [[0.06, 0.44], [0.52, 0.93]]) {
			const at = (x: number, t: number): Point => [x, 42 + (12 * (x - 80)) / 34 + t * (156 + (2 * (x - 80)) / 34)];
			const inset = poly(at(86, top), at(108, top), at(108, bottom), at(86, bottom));
			p.line(inset);
			p.fine(ruled(inset, p.cut.gap * 0.9, { lean: 18 }));
		}
		p.solid(oval(109.6, 130, 2.4));
		const light = poly([116, floor], [160, floor], [206, 226], [124, 226]);
		p.cover(light, 0);
		p.line(stroke([160, floor], [204, 225]), stroke([117, 213], [124, 225]));
		p.body(box(40, 166, 20, 32, 2));
		p.tone(box(40, 166, 20, 32, 2));
		for (const [lean, length] of [[-120, 34], [-92, 42], [-64, 34]]) leaf(p, 50, 166, length, lean, 7, { bend: 2 });
	},

	nothingDue: (p: Plate) => {
		wreath(p);
		ground(p);
		for (const [x, phase] of [[88, 0], [112, 1.4], [136, 0.4]]) {
			const steam = sample((t) => [x + 7 * Math.sin(t * turn + phase), 92 - 62 * t], 0, 1, 30);
			p.cover(strip(steam, p.cut.gap * 0.6), 0);
			p.mark(steam);
		}
		band(p, arc(166, 132, 24, -84, 92, 22), 5);
		const cup = close([...spline([[56, 104], [60, 142], [78, 170], [112, 178], [146, 170], [164, 142], [168, 104]])]);
		p.body(cup);
		p.shade(cup, 20);
		p.fine(weave([[60, 128], [164, 128]], 7, 7, p.cut.large ? 5 : 3), stroke([58.4, 118], [165.6, 118]), stroke([60, 138], [164, 138]));
		p.body(oval(112, 104, 56, 10));
		p.fine(oval(112, 105, 47, 6.5));
		p.body(oval(112, 186, 82, 10));
		p.fine(arc(112, 184, 60, 20, 160, 6));
		const biscuit = oval(184, 178, 17, 8);
		p.body(biscuit);
		p.solid(...[[178, 176], [188, 175], [184, 181]].map(([x, y]) => oval(x, y, 1.5)));
	},
};
