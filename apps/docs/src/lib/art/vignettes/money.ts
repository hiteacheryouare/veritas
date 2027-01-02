import { arc, box, close, grow, oval, poly, sample, shift, spin, spline, star, stroke, turned, within, type Line } from '../geometry.ts';
import { turn, type Point } from '../path.ts';
import { beside, lathework, rings, rose, ruled, spokes, strip, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { bow, cog, coin, coinStack, envelope, leaf } from '../props.ts';
import { cloud, floor, glow, ground, medal, ridge, ripples, roundTree, sea, sky, wreath } from '../scenery.ts';
import { standing, openEnvelope } from './shared.ts';

export const money = {
	sortedEnvelopes: (p: Plate) => {
		wreath(p);
		ground(p, 212);
		envelope(p, 78, 52, 112, 72, { seal: false });
		envelope(p, 62, 78, 118, 76, { seal: false });
		envelope(p, 46, 106, 124, 80, { seal: false });
		envelope(p, 30, 134, 130, 84);
	},

	pouring: (p: Plate) => {
		ripples(p, 120, 110, 30);
		const low = openEnvelope(p, 116, 142, 100, 62);
		const high = openEnvelope(p, 24, 70, 92, 58);
		const stream = spline([[70, 84], [84, 40], [126, 22], [160, 56], [166, 150]], false, 16);
		const half = (t: number) => 7 + 5 * Math.sin(t * Math.PI);
		p.cover(strip(stream, half));
		p.fine(weave(stream, half, 5, p.cut.large ? 6 : 3));
		low();
		high();
		coin(p, 131, 27, 15, true);
		ground(p, 212, 100);
	},

	crossing: (p: Plate) => {
		sky(p);
		cloud(p, 74, 74, 56);
		cloud(p, 168, 58, 44);
		sea(p, 168);
		const deck = (x: number) => 128 - 26 * Math.cos(((x - 120) / 112) * 1.5);
		for (const x of [30, 180]) {
			const bank = box(x, 78, 30, 96, 1);
			p.body(bank);
			p.tone(grow(bank, -p.cut.gap));
			p.body(poly([x - 6, 78], [x + 15, 58], [x + 36, 78]));
		}
		const top = sample((x) => [x, deck(x)], 14, 226, 60);
		const arch = close([...top, [226, 176], [206, 176], ...arc(120, 178, 74, 0, -180, 56), [14, 176]]);
		p.body(arch);
		p.fine(within(arch, Array.from({ length: p.cut.large ? 5 : 2 }, (_, i) => arc(120, 178, 74 + p.cut.gap * (i + 1), 180, 360, 56 + p.cut.gap * (i + 1) * 0.72))));
		p.fine(within(arch, spokes(120, 178, 60, 120, p.cut.large ? 44 : 18)));
		p.cover(strip(top, p.cut.gap * 0.8), 0);
		p.rim(beside(top, p.cut.gap * 0.8), beside(top, -p.cut.gap * 0.8));
		coin(p, 120, 78, 21, true);
	},

	billsOnALine: (p: Plate) => {
		sky(p);
		cloud(p, 158, 52, 58);
		ridge(p, [[12, 182], [60, 166], [120, 176], [180, 160], [228, 180]]);
		ground(p);
		for (const x of [26, 214]) p.body(box(x - 3.5, 58, 7, floor - 58, 1.5));
		const rope = (x: number) => 70 + 20 * (1 - ((x - 120) / 94) ** 2);
		p.rim(sample((x) => [x, rope(x)], 29, 211, 40));
		[[48, 5], [87, -3], [128, 4], [168, -5]].forEach(([x, lean], i) => {
			const y = rope(x + 15);
			const hang = (line: Line) => spin(shift(line, x, y), lean, x + 15, y);
			const tall = [62, 80, 58, 70][i];
			const sheet = hang(poly([0, 0], [32, 0], ...Array.from({ length: 9 }, (_, n): Point => [32 - n * 4, tall + (n % 2 === 0 ? 0 : 5)])));
			(i === 1 ? p.markBody : p.body)(sheet);
			const rows = Math.floor((tall - 16) / (p.cut.gap * 1.6));
			(i === 1 ? p.markFine : p.fine)(Array.from({ length: rows }, (_, n) => hang(stroke([6, 12 + n * p.cut.gap * 1.6], [n % 3 === 2 ? 18 : 26, 12 + n * p.cut.gap * 1.6]))));
			for (const at of [5, 27]) p.solid(hang(box(at - 1.8, -5, 3.6, 11, 1)));
		});
	},

	payday: (p: Plate) => {
		glow(p, 120, 150, 66);
		p.cover(oval(120, 150, 62), 0);
		p.rim(oval(120, 150, 58));
		p.line(spokes(120, 150, 50, 54, p.cut.large ? 72 : 36));
		p.fine(oval(120, 150, 46));
		p.fine(lathework(120, 150, { inner: 20, outer: 44, lobes: p.cut.large ? 16 : 10, waves: 1, step: p.cut.large ? 4 : 5, swell: 7 }));
		p.markSolid(rose(120, 138, 13, 8, 0.45));
		sea(p, 156);
	},

	clockwork: (p: Plate) => {
		wreath(p);
		cog(p, 86, 92, 50, 16);
		cog(p, 158, 122, 32, 10, 8, true);
		cog(p, 104, 166, 27, 9, 6);
		p.body(oval(182, 72, 18));
		p.fine(oval(182, 72, 12));
		p.solid(oval(182, 72, 3.5));
	},

	theClimb: (p: Plate) => {
		sky(p);
		cloud(p, 56, 92, 50);
		const back = poly([136, floor], [186, 92], [228, floor]);
		p.body(back);
		p.fine(within(back, ruled(poly([186, 92], [228, floor], [196, floor], [190, 140]), p.cut.gap, { lean: 62 })));
		const peak = poly([16, floor], [64, 128], [78, 134], [112, 54], [140, 108], [150, 104], [206, floor]);
		p.body(peak);
		p.fine(within(peak, ruled(poly([112, 54], [140, 108], [150, 104], [206, floor], [136, floor], [142, 166], [126, 134], [124, 96]), p.cut.gap, { lean: 62 })));
		const snow = poly([112, 54], [96, 92], [104, 86], [110, 98], [118, 86], [124, 94], [130, 89]);
		p.cover(snow, 0);
		p.rim(snow);
		const path = spline([[78, floor], [104, 184], [134, 172], [120, 158], [92, 148], [98, 134], [122, 124], [116, 108]], false, 14);
		const wide = (t: number) => 5 - 3.6 * t;
		p.cover(strip(path, wide), 0);
		p.line(beside(path, wide), beside(path, (t) => -wide(t)));
		p.rim(stroke([112, 56], [112, 22]));
		p.markSolid(close([...sample((t) => [112 + 30 * t, 24 + 2.5 * Math.sin(t * turn)], 0, 1, 12), ...sample((t) => [142 - 30 * t, 42 + 2.5 * Math.sin((1 - t) * turn)], 0, 1, 12)]));
		ground(p);
	},

	theRosette: (p: Plate) => {
		glow(p, 120, 100, 72);
		for (const side of [-1, 1]) {
			const tail = poly([120 + side * 6, 130], [120 + side * 46, 122], [120 + side * 64, 220], [120 + side * 42, 204], [120 + side * 28, 224]);
			p.markBody(tail);
			p.markFine(...[0.34, 0.66].map((t) => stroke([120 + side * (6 + 40 * t), 134], [120 + side * (28 + 36 * t), t < 0.5 ? 212 : 208])));
		}
		const frill = sample((t) => {
			const r = 68 + 4 * Math.cos(28 * t);
			return [120 + r * Math.cos(t), 100 + r * Math.sin(t)];
		}, 0, turn, 336);
		p.body(frill);
		p.fine(spokes(120, 100, 52, 63, p.cut.large ? 112 : 28));
		p.body(oval(120, 100, 50));
		p.fine(oval(120, 100, 46));
		p.fine(lathework(120, 100, { inner: 20, outer: 43, lobes: 16, waves: 1, step: p.cut.large ? 4 : 8, swell: 7 }));
		const centre = star(120, 100, 14, 6, 5);
		p.cover(centre);
		p.solid(centre);
	},

	shrinkingPiles: (p: Plate) => {
		sky(p);
		ground(p);
		const tall = p.cut.large ? 9 : 14;
		[[44, 14], [88, 9], [129, 5], [167, 2]].forEach(([x, count]) => coinStack(p, x, floor, 19, p.cut.large ? count : Math.max(1, Math.round(count * 0.64)), tall));
		p.rim(spline([[202, floor], [201, 184], [203, 172]]));
		leaf(p, 202, 180, 22, -150, 6.5, { marked: true, bend: 3 });
		leaf(p, 202, 176, 24, -38, 7, { marked: true, bend: -3 });
	},

	homeFree: (p: Plate) => {
		glow(p, 120, 110, 30);
		ridge(p, [[10, 176], [60, 156], [120, 172], [180, 152], [230, 176]]);
		ground(p);
		roundTree(p, 40, floor, 88);
		roundTree(p, 206, floor, 68);
		p.body(box(150, 66, 14, 40));
		const walls = box(66, 112, 108, floor - 112);
		p.body(walls);
		p.tone(walls);
		const roof = poly([120, 50], [192, 116], [48, 116]);
		p.body(roof);
		p.tone(p.fence(roof, p.cut.gap * 1.4), 45, p.cut.gap * 0.9);
		const loft = oval(120, 90, 10);
		p.body(loft);
		p.fine(stroke([110, 90], [130, 90]), stroke([120, 80], [120, 100]));
		for (const x of [76, 140]) {
			p.body(box(x, 134, 24, 26, 1));
			p.fine(stroke([x + 12, 134], [x + 12, 160]), stroke([x, 147], [x + 24, 147]));
		}
		const door = box(109, 146, 22, floor - 146);
		p.cover(door);
		p.markSolid(grow(door, -1));
		const step = poly([104, floor], [136, floor], [154, 224], [84, 224]);
		p.cover(step, 0);
		p.line(stroke([104, floor], [84, 224]), stroke([136, floor], [154, 224]));
	},

	theJar: (p: Plate) => {
		medal(p);
		ground(p);
		const jar = turned(120, [[30, 84], [30, 92], [50, 112], [52, 184], [46, 197], [0, 198]]);
		p.body(jar);
		const r = p.cut.large ? 11 : 16;
		const rows = p.cut.large ? 5 : 3;
		for (let row = rows - 1; row >= 0; row--) {
			for (let i = 0; i < 5; i++) {
				const at: Point = [120 + (i - 2 + (row % 2) * 0.5) * r * 1.86, 184 - row * r * 1.25 - (i % 2) * 2];
				const face = oval(...at, r);
				const seen = within(jar, [face]);
				if (seen.length === 0) continue;
				const lump = seen[0] === face ? face : close(seen[0]);
				p.cover(lump, 0);
				p.line(seen);
				p.fine(within(jar, [p.cut.large ? rose(...at, r * 0.66, 6, 0.2) : oval(...at, r * 0.45)]));
			}
		}
		p.rim(jar);
		p.rim(spline([[120, 118], [118, 92], [121, 58]]));
		leaf(p, 119, 88, 46, -160, 12, { marked: true, bend: 7 });
		leaf(p, 120, 74, 46, -28, 12, { marked: true, bend: -7 });
		leaf(p, 121, 60, 34, -104, 9, { marked: true, bend: 3 });
		p.cover(poly([84, 86], [156, 86], [156, 90], [84, 90]), 0);
		p.rim(arc(120, 84, 34, 0, 180, 7));
		p.rim(arc(120, 84, 34, 180, 250, 7), arc(120, 84, 34, 290, 360, 7));
	},

	nestEgg: (p: Plate) => {
		sky(p);
		const egg = (x: number, y: number, lean: number) => spin(turned(x, [[0, y - 34], [14, y - 26], [23, y - 2], [17, y + 18], [0, y + 24]]), lean, x, y);
		for (const [x, y, lean] of [[86, 112, -14], [154, 112, 14]]) {
			const shell = egg(x, y, lean);
			p.body(shell);
			p.shade(shell, 11);
		}
		const best = egg(120, 102, 0);
		p.markBody(best);
		p.markFine(within(grow(best, -p.cut.gap * 0.8), lathework(120, 98, { inner: 6, outer: 30, lobes: 10, waves: 1, step: 5, swell: 7 })));
		const nest = close([...arc(120, 124, 72, 0, 180, 58), ...arc(120, 124, 72, 180, 0, 15)]);
		p.cover(nest, 0);
		const strands = p.cut.large ? 9 : 5;
		for (let i = 0; i < strands; i++) {
			const t = i / (strands - 1);
			const bowl = arc(120, 124, 74 - t * 14, 4, 176, 15 + t * 42);
			p.fine(within(nest, weave(bowl, p.cut.large ? 4.6 : 6, 7 - t * 3, p.cut.large ? 3 : 2)));
		}
		p.rim(arc(120, 124, 72, 0, 180, 58), arc(120, 124, 72, 0, 180, 15));
		const bough = spline([[14, 196], [70, 186], [130, 184], [190, 172], [228, 158]], false, 14);
		p.body(strip(bough, (t) => 8 - 4 * t));
		leaf(p, 200, 168, 34, -74, 9, { bend: 4 });
		leaf(p, 46, 190, 32, 48, 8.5, { bend: -4 });
	},

	fannedCards: (p: Plate) => {
		wreath(p);
		const fan: [number, (face: Line) => Line[]][] = [
			[-26, (face) => ruled(face, p.cut.gap, { lean: 64 })],
			[-9, () => rings(120, 104, p.cut.gap * 2, 90, p.cut.gap * 1.3)],
			[8, () => lathework(146, 66, { inner: 14, outer: 52, lobes: 16, waves: 1, step: 4, swell: 9 })],
			[25, (face) => ruled(face, p.cut.gap, { lean: 70 }).concat(ruled(face, p.cut.gap, { lean: -20 }))],
		];
		for (const [lean, fill] of fan) {
			const face = spin(box(66, 40, 108, 80, 8), lean, 120, 190);
			p.body(face, within(grow(face, -p.cut.gap), fill(face)));
			p.fence(face);
		}
		const fold = box(38, 112, 164, 98, 14);
		p.body(fold);
		p.shade(p.fence(fold), 22);
		p.fine(box(38 + p.cut.gap * 1.8, 112 + p.cut.gap * 1.8, 164 - p.cut.gap * 3.6, 98 - p.cut.gap * 3.6, 9));
		const clasp = box(150, 142, 62, 36, 16);
		p.body(clasp);
		p.fence(clasp);
		p.markSolid(oval(172, 160, 7.5));
	},

	unwrapping: (p: Plate) => {
		glow(p, 120, 104, 20);
		const face = spin(box(62, 44, 110, 72, 8), -8, 120, 90);
		p.body(face);
		p.fine(within(p.fence(face), lathework(146, 74, { inner: 20, outer: 64, lobes: 18, waves: 1, step: 6, swell: 12 })));
		const parcel = box(44, 120, 152, 78, 3);
		p.body(parcel);
		p.tone(p.fence(parcel), 45);
		p.body(box(36, 108, 168, 18, 3));
		const ribbon = box(108, 126, 24, 72);
		p.cover(ribbon, 0);
		p.rim(stroke([108, 126], [108, 198]), stroke([132, 126], [132, 198]));
		p.fine(...[114, 120, 126].map((x) => stroke([x, 128], [x, 197])));
		ground(p);
		bow(p, 120, 136, 40);
	},

	theTram: (p: Plate) => {
		sky(p);
		[[22, 92, 26], [50, 70, 24], [168, 62, 26], [196, 88, 24]].forEach(([x, y, width], i) => {
			const tower = box(x, y, width, 184 - y);
			p.body(tower);
			p.tone(tower, i % 2 === 0 ? 0 : 90);
		});
		p.rim(stroke([10, 46], [230, 46]));
		p.line(stroke([120, 46], [104, 60], [120, 72], [136, 60], [120, 46]));
		const tram = close([[64, 182], [60, 96], ...spline([[60, 96], [72, 76], [120, 70], [168, 76], [180, 96]]), [176, 182]]);
		p.body(tram);
		const glass = close([[72, 138], [70, 100], ...spline([[70, 100], [78, 92], [120, 88], [162, 92], [170, 100]]), [168, 138]]);
		p.body(glass);
		p.fine(within(glass, ruled(box(118, 84, 60, 56), p.cut.gap, { lean: -45 })));
		p.rim(stroke([120, 89], [120, 138]));
		const sign = box(96, 75, 48, 9, 3);
		p.cover(sign);
		p.markSolid(sign);
		p.fine(weave([[66, 150], [174, 150]], 5, 9, 3));
		p.line(stroke([63, 143.5], [177, 143.5]), stroke([63.5, 156.5], [176.5, 156.5]));
		for (const x of [80, 160]) {
			p.body(oval(x, 169, 7));
			p.solid(oval(x, 169, 2.6));
		}
		p.body(box(56, 181, 128, 8, 3));
		for (const x of [88, 152]) p.solid(box(x - 9, 190, 18, 7, 2));
		ground(p, 199);
		p.rim(stroke([86, 200], [64, 226]), stroke([154, 200], [176, 226]));
	},

	theDrawers: (p: Plate) => {
		wreath(p);
		ground(p);
		const chest = box(52, 60, 136, 130, 3);
		for (const x of [60, 170]) p.body(box(x, 186, 10, 12));
		p.body(chest);
		p.shade(chest, 8, 0);
		p.body(box(44, 52, 152, 10, 3));
		for (const y of [70, 150]) {
			const front = box(62, y, 116, 32, 2);
			p.body(front);
			p.tone(p.fence(front));
			p.body(box(106, y + 12, 28, 8, 4));
		}
		p.body(poly([62, 106], [178, 106], [186, 116], [54, 116]));
		for (const [x, lean, kind] of [[72, -7, 0], [124, 5, 1]]) {
			const face = spin(box(x, 76, 46, 34, 4), lean, x + 23, 110);
			p.cover(face);
			p.fine(within(face, kind === 0 ? rings(x + 40, 82, 6, 50, p.cut.gap) : ruled(face, p.cut.gap, { lean: 30 })));
			p.rim(face);
		}
		const open = box(50, 112, 140, 36, 3);
		p.body(open);
		p.shade(p.fence(open), 12);
		const pull = box(102, 126, 36, 9, 4.5);
		p.cover(pull);
		p.markSolid(pull);
	},

	keptWarm: (p: Plate) => {
		medal(p);
		const cloth = poly([26, 178], [214, 178], [222, 222], [18, 222]);
		p.body(cloth);
		p.fine(...Array.from({ length: p.cut.large ? 11 : 5 }, (_, i) => {
			const x = 26 + (188 * (i + 1)) / (p.cut.large ? 12 : 6);
			return spline([[x, 180], [x + (x - 120) * 0.03 + 2, 200], [x + (x - 120) * 0.05, 220]]);
		}));
		const dome = close(arc(120, 168, 74, 180, 360, 98));
		p.body(dome);
		p.fine(...[0.9, 0.82, 0.74].slice(0, p.cut.large ? 3 : 1).map((by) => arc(120, 168, 74 * by, 196, 250, 98 * by)));
		p.fine(...[0.9, 0.84, 0.78, 0.72].slice(0, p.cut.large ? 4 : 1).map((by) => arc(120, 168, 74 * by, 318, 350, 98 * by)));
		p.body(oval(120, 62, 9));
		p.body(oval(120, 171, 92, 9));
		coinStack(p, 120, 170, 30, p.cut.large ? 4 : 2, p.cut.large ? 10 : 16, true);
	},

	tagBundle: (p: Plate) => {
		wreath(p);
		const tag = (line: Line, lean: number) => spin(line, lean, 120, 52);
		const shape = poly([120, 36], [150, 62], [150, 170], [90, 170], [90, 62]);
		const fills: [number, () => Line[]][] = [
			[38, () => ruled(shape, p.cut.gap)],
			[-36, () => ruled(shape, p.cut.gap, { lean: 45 }).concat(ruled(shape, p.cut.gap, { lean: -45 }))],
		];
		for (const [lean, fill] of fills) {
			const face = tag(shape, lean);
			p.body(face, within(grow(face, -p.cut.gap), fill().map((line) => tag(line, lean))));
			p.fence(face);
		}
		p.body(shape);
		p.fence(shape);
		p.mark(rose(120, 116, 24, 8, 0.2));
		p.markFine(oval(120, 116, 27));
		p.fine(stroke([102, 152], [138, 152]), stroke([102, 158], [128, 158]));
		p.body(oval(120, 57, 11));
		p.line(oval(120, 57, 5.5));
	},

	rainyDay: (p: Plate) => {
		const drops = p.cut.large ? 20 : 10;
		p.fine(Array.from({ length: drops * 8 }, (_, i) => {
			const [x, y] = [12 + ((i % drops) * 216) / drops + (Math.floor(i / drops) % 2) * (100 / drops), 20 + Math.floor(i / drops) * 22 + ((i * 7) % 11)];
			return stroke([x + 4, y], [x, y + 13]);
		}).filter(([[x, y]]) => Math.hypot(x - 120, y - 110) < 106));
		ground(p);
		const [half, high] = [84, 74];
		const canopy = close([...arc(120, 100, half, 180, 360, high), ...[3, 2, 1, 0].flatMap((i) => arc(120 + ((i - 1.5) * half) / 2, 100, half / 4, 0, -180, 10))]);
		const dry = poly([36, 98], [204, 98], [196, floor - 2], [44, floor - 2]);
		p.cover(dry, 0);
		standing(p, 'house', 78, 1.5, floor, 44, true);
		roundTree(p, 166, floor, 50);
		p.rim(stroke([120, 26], [120, 14]));
		const handle: Line = [[120, 90], [120, 178], ...arc(110, 178, 10, 0, 170)];
		p.cover(strip(handle, 2.6));
		p.mark(beside(handle, 1.8), beside(handle, -1.8));
		p.cover(canopy, 0);
		p.body(canopy);
		const gores = [-half / 2, 0, half / 2].map((x) => sample((t) => [120 + x * Math.sin((t * Math.PI) / 2), 100 - high * Math.cos((t * Math.PI) / 2)], 0, 1, 20));
		p.line(gores);
		p.fine(...Array.from({ length: p.cut.large ? 5 : 2 }, (_, i) => within(canopy, [arc(120, 100, half, 180, 360, high - (i + 1) * (p.cut.large ? 9 : 22))])));
		p.shade(canopy, 16, -60);
	},
};
