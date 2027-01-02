import { arc, box, close, flip, grow, oval, poly, resize, sample, spin, spline, stroke, turned, within, type Line } from '../geometry.ts';
import { turn, type Point } from '../path.ts';
import { rose, ruled, spokes, strip, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { band, coin, coinStack, leaf, leafShape } from '../props.ts';

export const motifs = {
	key: (p: Plate) => {
		const lean = (line: Line) => spin(line, -45, 24, 24);
		p.body(lean(poly([20, 22.2], [47, 22.2], [47, 31], [42.5, 31], [42.5, 28], [39, 28], [39, 31], [34.5, 31], [34.5, 25.8], [20, 25.8])));
		const bowRing = lean(oval(11.5, 24, 11));
		p.body(bowRing);
		const [x, y] = lean([[11.5, 24]])[0];
		if (p.cut.large) p.fine(twist(x, y, 7.6, 1.8, 12, 3));
		p.markSolid(oval(x, y, p.cut.large ? 3.8 : 4.6));
	},

	ledger: (p: Plate) => {
		p.markBody(poly([29, 36], [35, 36], [35, 46], [32, 43], [29, 46]));
		p.body(box(7, 4, 34, 38, 3));
		p.rim(stroke([14, 4], [14, 42]));
		if (p.cut.large) p.fine(ruled(box(8, 5, 5.5, 36), 2.7));
		p.line(box(20, 11, 15, 10, 1.5));
		if (p.cut.large) p.fine(stroke([23, 14.6], [32, 14.6]), stroke([23, 17.4], [29, 17.4]));
		p.shade(box(14, 4, 27, 38, 3), 5);
	},

	openBook: (p: Plate) => {
		const page: Line = close([...spline([[24, 13], [16, 9], [4, 10]]), ...spline([[4, 38], [16, 37], [24, 41]])]);
		for (const side of [page, flip(page, 24)]) p.body(side);
		const rows = p.cut.large ? [16.5, 21, 25.5, 30] : [18, 27];
		for (const y of rows) {
			const row = spline([[8.5, y - 0.5], [14, y - 0.6], [20.5, y + 1.6]]);
			p.fine(row, flip(row, 24));
		}
		p.markSolid(poly([33, 10], [38.5, 9.9], [38.5, 21], [35.7, 18], [33, 21]));
	},

	scale: (p: Plate) => {
		p.body(box(13, 40, 22, 4, 2));
		p.body(poly([22.4, 10], [25.6, 10], [26.5, 40], [21.5, 40]));
		p.rim(spline([[6, 13], [15, 10.5], [24, 11.5], [33, 10.5], [42, 13]]));
		for (const x of [9.5, 38.5]) {
			p.fine(stroke([x - 6.5, 27], [x, 12], [x + 6.5, 27]));
			p.body(close(arc(x, 27, 7.4, 0, 180, 5)));
		}
		p.body(oval(24, 8, 3.4));
		p.markSolid(oval(38.5, 22.6, 3.5));
	},

	lamp: (p: Plate) => {
		p.fine(spokes(28, 13, 15, (i) => (i % 2 === 0 ? 21.5 : 18.5), p.cut.large ? 8 : 4, 30, p.cut.large ? 74 : 80));
		const arm = [stroke([14, 40], [8.5, 25]), stroke([8.5, 25], [23, 10])];
		p.body(strip(arm[0], 1.3));
		p.body(strip(arm[1], 1.3));
		p.body(oval(8.5, 25, 2.9));
		p.body(close([...arc(14, 43.5, 11.5, 180, 360, 5)]));
		const shade = spin(close([[20.5, 2], [27.5, 2], ...spline([[27.5, 5], [35, 11], [38, 18]]), [10, 18], ...spline([[10, 18], [13, 11], [20.5, 5]])]), -30, 24, 10);
		p.markBody(shade);
		if (p.cut.large) p.markFine(grow(shade, -p.cut.gap));
	},

	pillar: (p: Plate) => {
		const shaft = poly([14.5, 12], [33.5, 12], [35, 38], [13, 38]);
		p.body(shaft);
		const flutes = p.cut.large ? 9 : 3;
		p.fine(Array.from({ length: flutes }, (_, i) => {
			const u = Math.sin(((i + 1) / (flutes + 1) - 0.5) * Math.PI);
			return stroke([24 + u * 9.5, 12], [24 + u * 11, 38]);
		}));
		p.body(box(10.5, 8.5, 27, 4.5, 2));
		p.body(box(7, 4, 34, 5, 1.5));
		p.body(box(10.5, 36, 27, 4.5, 2));
		const foot = box(6, 40, 36, 4.5, 1.5);
		p.cover(foot);
		p.markSolid(foot);
	},

	laurel: (p: Plate) => {
		const pairs = p.cut.large ? 6 : 3;
		for (const mirrored of [false, true]) {
			const branch = arc(24, 23, 16, 100, 246);
			p.line(mirrored ? flip(branch, 24) : branch);
			for (let i = 0; i < pairs; i++) {
				const at = 112 + (i * 134) / (pairs - 1);
				const [x, y] = arc(24, 23, 16, at, at + 1)[0];
				for (const side of [-1, 1]) {
					const { shape } = leafShape(x, y, p.cut.large ? 8 : 8.4, at + 90 + side * 36, p.cut.large ? 2 : 2.6);
					p.body(mirrored ? flip(shape, 24) : shape);
				}
			}
		}
		p.markSolid(oval(24, 23, 5.5));
	},

	hourglass: (p: Plate) => {
		const glass = turned(24, [[12.5, 8], [12.5, 13], [8, 19], [1.8, 24], [8, 29], [12.5, 35], [12.5, 40]]);
		p.body(glass);
		p.fine(within(glass, ruled(box(8, 15, 32, 8), p.cut.large ? 1.7 : 3.4, { from: 0 })));
		const heap = spline([[15, 37.6], [19.5, 34.6], [24, 30.6], [28.5, 34.6], [33, 37.6]]);
		p.markSolid(close(heap));
		p.fine(stroke([24, 24], [24, 29]));
		for (const y of [3.5, 39.7]) {
			const cap = box(7, y, 34, 4.8, 1.8);
			p.cover(cap, 0);
			p.rim(cap);
			if (p.cut.large) p.fine(stroke([10, y + 2.4], [38, y + 2.4]));
		}
	},

	compass: (p: Plate) => {
		p.body(oval(24, 24, 20));
		p.line(spokes(24, 24, p.cut.large ? 16.2 : 15.5, 18.6, p.cut.large ? 24 : 4, 0));
		if (p.cut.large) p.fine(oval(24, 24, 14.6));
		const needle = (half: Line) => spin(half, 35, 24, 24);
		const south = needle(poly([20.2, 24], [27.8, 24], [24, 37]));
		p.body(south);
		const north = needle(poly([20.2, 24], [27.8, 24], [24, 11]));
		p.markSolid(north);
	},

	lighthouse: (p: Plate) => {
		for (const side of [-1, 1]) p.fine(...(p.cut.large ? [-4.5, -1.5, 1.5, 4.5] : [-3.5, 3.5]).map((reach) => stroke([24 + side * 7, 11 + reach * 0.3], [24 + side * 20, 11 + reach * 1.5])));
		const tower = poly([19, 17], [29, 17], [32, 41], [16, 41]);
		p.body(tower);
		for (const [top, bottom] of [[22, 27.5], [33, 38.5]]) p.fine(within(tower, ruled(box(10, top, 28, bottom - top), p.cut.large ? 1.6 : 2.6)));
		p.rim(stroke([16.5, 17], [31.5, 17]));
		p.body(box(19.5, 7.5, 9, 9.5));
		p.body(close(arc(24, 7.5, 6, 180, 360, 4.5)));
		p.rim(spline([[5, 43], [14, 40.5], [24, 42.5], [34, 40.5], [43, 43]]));
		p.markSolid(oval(24, 12.3, 2.7));
	},

	beehive: (p: Plate) => {
		const tiers = p.cut.large ? 6 : 4;
		const height = 34 / tiers;
		for (let i = 0; i < tiers; i++) {
			const y = 6 + i * height;
			const half = 18 * Math.sqrt(1 - (1 - (i + 0.85) / tiers) ** 2 * 0.86);
			const tier = box(24 - half, y, half * 2, height, height / 2);
			p.body(tier);
			if (p.cut.large) p.shade(tier, 3.4, 60, 2);
		}
		p.rim(stroke([4, 42], [44, 42]));
		const door = close(arc(24, 40, 4.6, 180, 360, 6.5));
		p.cover(door);
		p.markSolid(door);
	},

	acorn: (p: Plate) => {
		const nut = turned(24, [[14, 19], [13.6, 27], [9, 36], [2.4, 41.5], [0, 45]]);
		p.body(nut);
		p.shade(nut, 5);
		const cap = close([...arc(24, 20, 17, 180, 360, 12), ...arc(24, 20, 17, 0, 180, 3.4)]);
		p.body(cap);
		p.fine(ruled(cap, p.cut.gap * 1.15, { lean: 38 }), ruled(cap, p.cut.gap * 1.15, { lean: -38 }));
		p.rim(spline([[24, 8], [24.5, 5], [27, 3]]));
		leaf(p, 26.5, 5.5, 16, 8, 3.6, { marked: true });
	},

	oak: (p: Plate) => {
		p.body(close([...spline([[18.5, 44], [21, 37], [20, 27]]), ...spline([[28, 27], [27, 37], [29.5, 44]])]));
		const crown = sample((t) => {
			const r = 1 + 0.17 * Math.abs(Math.sin(4.5 * t));
			return [24 + 17.5 * r * Math.cos(t), 18.5 + 13 * r * Math.sin(t)];
		}, 0, turn, 144);
		p.body(crown);
		if (p.cut.large) {
			p.fine(resize(crown, 0.86, 24, 18.5));
			p.shade(resize(crown, 0.86, 24, 18.5), 8);
			p.fine(...[[15, 14], [26, 11], [20, 21]].map(([x, y]) => arc(x, y, 4, 190, 340)));
		}
		p.rim(stroke([6, 44], [42, 44]));
		const nut = oval(31, 21, p.cut.large ? 2.3 : 3.2, p.cut.large ? 2.9 : 3.8);
		p.cover(nut);
		p.markSolid(nut);
	},

	sprout: (p: Plate) => {
		p.rim(spline([[24, 33.6], [23.4, 26], [24.4, 17]]));
		leaf(p, 23.6, 25, 20, -158, 5.6, { marked: true, bend: 3 });
		leaf(p, 24.2, 20, 21, -42, 6, { marked: true, bend: -3 });
		const [x, base] = [24, 44];
		coinStack(p, x, base, 18, 1, 5);
		p.cover(oval(24, 33.5, 3.4, 1.3), 0);
		p.rim(stroke([24, 33.6], [23.7, 30]));
	},

	anchor: (p: Plate) => {
		band(p, arc(24, 26, 17, 12, 168), 2.1);
		for (const side of [-1, 1]) {
			const fluke = poly([24 + side * 21.5, 23.5], [24 + side * 11.5, 29.5], [24 + side * 20, 33.5]);
			p.body(fluke);
		}
		p.body(box(22, 13, 4, 30, 1));
		p.body(box(14, 17, 20, 4, 2));
		const ring = oval(24, 8.5, 5);
		p.cover(ring, 0);
		p.mark(ring);
	},

	bridge: (p: Plate) => {
		const sag = (t: number) => 9 + 17 * (1 - (2 * t - 1) ** 2);
		p.line(sample((t) => [12 + 24 * t, sag(t)], 0, 1, 24), stroke([12, 9], [2, 28]), stroke([36, 9], [46, 28]));
		const hangers = p.cut.large ? 10 : 3;
		p.fine(Array.from({ length: hangers - 1 }, (_, i) => {
			const t = (i + 1) / hangers;
			return stroke([12 + 24 * t, sag(t)], [12 + 24 * t, 30]);
		}));
		if (p.cut.large) for (const side of [-1, 1]) p.fine(...[0.3, 0.55, 0.8].map((t) => stroke([24 + side * (12 + 10 * t), 9 + 19 * t], [24 + side * (12 + 10 * t), 30])));
		for (const x of [12, 36]) p.body(poly([x - 2, 5], [x + 2, 5], [x + 2.6, 41], [x - 2.6, 41]));
		const deck = box(1.5, 29.5, 45, p.cut.large ? 3.4 : 3.8, 1);
		p.cover(deck);
		p.markSolid(deck);
		const water = (y: number) => sample((t) => [3 + 42 * t, y + 0.9 * Math.sin(t * turn * 4)], 0, 1, 50);
		p.fine(water(43.5), ...(p.cut.large ? [water(41), water(46)] : []));
	},

	house: (p: Plate) => {
		p.body(box(32, 7, 5.5, 12));
		const walls = box(8.5, 20, 31, 24, 1);
		p.body(walls);
		p.fence(walls);
		if (p.cut.large) for (const x of [12.5, 29.5]) {
			p.line(box(x, 28, 6, 6.5, 0.6));
			p.fine(stroke([x + 3, 28], [x + 3, 34.5]), stroke([x, 31.2], [x + 6, 31.2]));
		}
		const roof = poly([24, 4], [46, 22.5], [2, 22.5]);
		p.body(roof);
		p.tone(p.fence(roof, 2.4), 0);
		const door = box(20, 29, 8, 15, 1);
		p.cover(door);
		p.markSolid(door);
	},

	bell: (p: Plate) => {
		p.body(oval(24, 7, 3));
		const shape = turned(24, [[0, 8], [7, 10], [11, 18], [12.5, 29], [18, 36]], true);
		p.body(shape);
		p.shade(shape, 6);
		if (p.cut.large) p.fine(weave([[13.5, 24], [34.5, 24]], 2, 5, 3), stroke([13, 21.2], [35, 21.2]), stroke([12.4, 26.8], [35.6, 26.8]));
		p.body(box(5, 33.5, 38, 4.6, 2.2));
		p.markSolid(close(arc(24, p.cut.large ? 40 : 40.6, 5, 0, 180, 4.4)));
	},

	umbrella: (p: Plate) => {
		const canopy = close([...arc(24, 25, 20, 180, 360, 18), ...[2, 1, 0].flatMap((i) => arc(24 + (i - 1) * 13.33, 25, 6.67, 0, -180, 3.4))]);
		const handle = [stroke([24, 24], [24, 38]), arc(20, 38, 4, 0, 170)];
		p.rim(stroke([24, 7], [24, 3.5]));
		p.mark([...handle[0], ...handle[1]] as Line);
		p.cover(canopy, 0);
		p.body(canopy);
		p.line(...[-1, 1].map((side) => sample((t) => [24 + side * 6.67 * Math.sin((t * Math.PI) / 2), 25 - 18 * Math.cos((t * Math.PI) / 2)], 0, 1, 16)));
		if (p.cut.large) p.shade(canopy, 5, -45);
		if (p.cut.large) p.fine(...[[7, 31], [11, 37], [35, 32], [40, 38], [33, 41]].map(([x, y]) => stroke([x, y], [x - 1.6, y + 4.5])));
	},

	sailboat: (p: Plate) => {
		p.rim(stroke([25, 4], [25, 34]));
		const main = close([...spline([[22.5, 7], [17, 19], [6, 31]]), [22.5, 31]]);
		p.body(main);
		p.tone(main, 0);
		const jib = close([...spline([[28, 10], [37, 19], [40, 31]]), [28, 31]]);
		p.markBody(jib);
		if (p.cut.large) p.markFine(ruled(jib, 2.7));
		p.body(close([...spline([[5, 35], [24, 36], [44, 34.5]]), ...spline([[37, 42], [24, 43], [12, 42]])]));
		if (p.cut.large) p.fine(sample((t) => [3 + 42 * t, 45.6 + 0.8 * Math.sin(t * turn * 4)], 0, 1, 50));
	},

	balloon: (p: Plate) => {
		p.fine(stroke([18, 31], [21, 38]), stroke([30, 31], [27, 38]));
		p.body(box(20, 37.5, 8, 6.5, 1.5));
		const envelopeShape = turned(24, [[0, 3.5], [10, 6], [15.5, 15], [12, 25], [6.5, 32], [0, 32.4]]);
		p.body(envelopeShape);
		if (p.cut.large) p.shade(envelopeShape, 5);
		for (const half of [10, 4]) p.line(spline([[24 - half * 0.15, 3.8], [24 - half * 0.85, 9], [24 - half, 16], [24 - half * 0.8, 25], [24 - half * 0.45, 32]]), spline([[24 + half * 0.15, 3.8], [24 + half * 0.85, 9], [24 + half, 16], [24 + half * 0.8, 25], [24 + half * 0.45, 32]]));
		const gore = turned(24, [[0, 5.5], [3, 9], [4 - p.cut.line, 16], [2.4, 25], [1.2, 30]].map(([half, y]): Point => [Math.max(0, half), y]));
		p.cover(gore, 0);
		p.markSolid(gore);
	},

	basket: (p: Plate) => {
		band(p, arc(24, 24, 14, 180, 360, 19), 1.7);
		const fruit = close([...arc(18.5, 19.5, 6.8, 165, 375), [25, 22.5], [12, 22.5]]);
		coin(p, 31, 20, 6.4);
		const wicker = poly([6, 24], [42, 24], [38, 44], [10, 44]);
		p.cover(wicker);
		const rows = p.cut.large ? 4 : 2;
		p.fine(...Array.from({ length: rows }, (_, i) => within(wicker, weave([[4, 29 + ((i + 0.3) * 15) / rows], [44, 29 + ((i + 0.3) * 15) / rows]], 7 / rows, p.cut.large ? 7 : 4, 3))));
		p.rim(wicker);
		const rimBand = box(3.5, 23, 41, 5, 2.5);
		p.cover(fruit);
		p.body(rimBand);
		p.markSolid(grow(fruit, -0.4));
	},

	teacup: (p: Plate) => {
		band(p, arc(36, 27, 6.5, -80, 90, 6), 1.5);
		const cup = close([...spline([[7, 19], [8.5, 30], [14, 37], [22, 38.5], [30, 37], [35.5, 30], [37, 19]])]);
		p.body(cup);
		p.shade(cup, 6);
		if (p.cut.large) p.fine(weave([[10, 24.5], [34, 24.5]], 2, 5, 3));
		p.body(oval(22, 42, 19, 2.4));
		p.mark(...(p.cut.large ? [15, 22, 29] : [17, 27]).map((x) => sample((t) => [x + 1.8 * Math.sin(t * turn), 14.5 - 11 * t], 0, 1, 20)));
	},

	signpost: (p: Plate) => {
		p.body(box(22, 4, 4, 40, 1));
		const right = poly([12, 8], [37, 8], [43, 13.5], [37, 19], [12, 19]);
		p.markBody(right);
		if (p.cut.large) p.markFine(ruled(right, 2.7));
		const left = poly([36, 22.5], [11, 22.5], [5, 28], [11, 33.5], [36, 33.5]);
		p.body(left);
		p.tone(left);
		p.rim(stroke([12, 44], [36, 44]));
	},

	magnifier: (p: Plate) => {
		const handle = spin(box(33, 21, 15, 6.5, 3), 45, 20, 20);
		p.markBody(handle);
		p.body(oval(19.5, 19.5, 15.5));
		if (p.cut.large) {
			p.fine(oval(19.5, 19.5, 12.8));
			p.fine(within(oval(19.5, 19.5, 11.6), weave([[4, 21], [36, 21]], 6.4, 2.5, 7)));
		} else p.fine(arc(19.5, 19.5, 9, 190, 260));
	},

	pen: (p: Plate) => {
		const lean = (line: Line) => spin(line, 42, 24, 22);
		const nib = lean(close([...spline([[17.5, 8], [15, 22], [24, 42]]), ...spline([[24, 42], [33, 22], [30.5, 8]])]));
		p.body(nib);
		p.shade(nib, 4.5, -45);
		p.rim(lean(stroke([24, 42], [24, 24])));
		const eye = lean(oval(24, 21.5, 2.7));
		p.body(eye);
		p.body(lean(box(15.5, 2, 17, 7, 2)));
		p.mark(spline([[9, 40.5], [17, 44], [26, 41], [34, 44], [44, 41.5]]));
	},

	door: (p: Plate) => {
		p.rim(stroke([3, 43], [45, 43]));
		p.body(poly([8.5, 43], [8.5, 4], [39.5, 4], [39.5, 43]));
		p.line(stroke([12, 7.5], [36, 7.5], [36, 43]));
		const light = p.cut.large ? 28.4 : 29.4;
		p.markSolid(poly([light, 10], [33.6, 10], [33.6, 40.6], [light, 40.6]));
		const leafDoor = poly([12, 7.5], [25.5, 11.5], [25.5, 46.5], [12, 43]);
		p.cover(leafDoor, 0.4);
		p.rim(leafDoor);
		if (p.cut.large) p.fine(poly([14.6, 11], [22.9, 13.5], [22.9, 25], [14.6, 23.4]), poly([14.6, 27], [22.9, 28.6], [22.9, 42.6], [14.6, 40.6]));
		p.solid(oval(23.2, 27, p.cut.large ? 0.8 : 1.2));
	},

	award: (p: Plate) => {
		for (const side of [-1, 1]) p.markBody(poly([24 + side * 2, 28], [24 + side * 11, 26], [24 + side * 15, 44], [24 + side * 9.5, 40.5], [24 + side * 6, 45]));
		const frill = sample((t) => [24 + (15.6 + 1.1 * Math.cos(16 * t)) * Math.cos(t), 18.5 + (15.6 + 1.1 * Math.cos(16 * t)) * Math.sin(t)], 0, turn, 200);
		p.body(frill);
		if (p.cut.large) p.fine(spokes(24, 18.5, 10.8, 14.2, 32));
		p.rim(oval(24, 18.5, p.cut.large ? 9.8 : 9.4));
		p.fine(rose(24, 18.5, p.cut.large ? 7.6 : 5.5, p.cut.large ? 8 : 5, 0.2));
	},

	kite: (p: Plate) => {
		const sail = poly([30, 3.5], [44, 17], [21, 32], [17, 11]);
		p.body(sail);
		const quarter = poly([30, 3.5], [44, 17], [27, 14.5]);
		p.rim(stroke([30, 3.5], [21, 32]), stroke([17, 11], [44, 17]));
		p.cover(quarter, 0);
		p.markBody(quarter);
		p.tone(poly([44, 17], [21, 32], [26, 13.8]), 45);
		p.line(spline([[21, 32], [14, 34], [14, 41], [7, 42], [4, 45]]));
		p.solid(...[[13.6, 36.5], [9.8, 41.8]].map(([x, y]) => oval(x, y, p.cut.large ? 1.5 : 2)));
	},
};
