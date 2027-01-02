import { arc, box, close, flip, oval, poly, sample, spin, spline, stroke, turned, within, type Line } from '../geometry.ts';
import { turn, type Point } from '../path.ts';
import { beside, lathework, rose, ruled, spokes, strip, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { coin, coinStack } from '../props.ts';
import { bird, cloud, floor, glow, ground, medal, night, pine, ridge, ripples, sky, wreath } from '../scenery.ts';
import { standing } from './shared.ts';

export const seeing = {
	skyline: (p: Plate) => {
		sky(p, 1.2);
		const towers = [[20, 64, 26], [48, 96, 30], [80, 78, 24], [106, 124, 32], [140, 104, 26], [168, 142, 32], [202, 88, 22]];
		towers.forEach(([x, height, width], i) => {
			const tower = box(x, floor - height, width, height);
			p.body(tower);
			const inner = p.fence(tower);
			if (i % 4 === 0) p.tone(inner);
			if (i % 4 === 1) p.tone(inner, 45);
			if (i % 4 === 2) p.tone(inner, 90, p.cut.gap * 0.9);
			if (i % 4 === 3) p.fine(within(inner, weave([[x + width / 2, floor - height - 4], [x + width / 2, floor + 4]], width * 0.34, p.cut.large ? 5 : 3, p.cut.large ? 4 : 2)));
		});
		ground(p);
		const line = spline([[10, 118], [38, 104], [66, 84], [92, 92], [122, 56], [150, 66], [184, 32], [226, 20]]);
		p.cover(strip(line, p.cut.rim * 0.7));
		p.mark(line);
	},

	openLedger: (p: Plate) => {
		wreath(p);
		ground(p, 196);
		p.body(poly([18, 84], [222, 84], [230, 196], [10, 196]));
		for (let i = p.cut.large ? 4 : 2; i >= 0; i--) {
			const by = i * (p.cut.large ? 2.6 : 4);
			const page: Line = close([...spline([[120, 80], [84, 64], [26, 72]]), ...spline([[18 - by * 0.4, 180 + by], [82, 172 + by], [120, 188 + by]])]);
			for (const side of [page, flip(page, 120)]) p.body(side);
		}
		const rows = p.cut.large ? 11 : 4;
		const across = (t: number, from: number, to: number) => sample((u) => {
			const x = 26 - 8 * t + (94 + 8 * t) * u;
			return [x, 72 + 108 * t + (8 * u - 20 * Math.sin(u * Math.PI) * 0.72)];
		}, from, to, 16);
		for (let i = 0; i < rows; i++) {
			const t = 0.12 + (i * 0.7) / (rows - 1);
			p.fine(across(t, 0.12, 0.62), across(t, 0.74, 0.92));
			if (i < rows - 2) p.fine(flip(across(t, 0.12, 0.3), 120), flip(across(t, 0.42, 0.9), 120));
		}
		p.line(flip(across(0.1 + 0.76 * 0.84, 0.08, 0.32), 120));
		p.mark(flip(across(0.83, 0.08, 0.32), 120), flip(across(0.87 + (p.cut.large ? 0 : 0.03), 0.08, 0.32), 120));
		p.line(stroke([120, 82], [120, 187]));
		p.cover(poly([127, 38], [137, 32], [188, 116], [186, 128], [176, 122]));
		p.body(poly([127, 38], [137, 32], [184, 110], [174, 116]));
		p.fine(stroke([132, 35], [179, 113]));
		p.body(poly([174, 116], [184, 110], [187, 128]));
	},

	evenScale: (p: Plate) => {
		glow(p, 120, 96, 26);
		ground(p);
		p.body(box(76, 184, 88, 14, 4));
		p.body(box(90, 174, 60, 11, 4));
		const post = turned(120, [[4, 50], [5, 90], [9, 100], [5, 110], [7, 160], [14, 176]]);
		p.body(post);
		p.shade(post, 5, 0);
		const beam = sample((t) => [34 + 172 * t, 54 - 9 * Math.cos((2 * t - 1) * turn)], 0, 1, 50);
		p.body(strip(beam, (t) => 2.4 + 2.6 * Math.sin(t * Math.PI)));
		p.body(oval(120, 44, 13));
		p.fine(rose(120, 44, 9, 8, 0.2));
		for (const x of [38, 202]) {
			p.line(stroke([x - 30, 136], [x, 50], [x + 30, 136]), stroke([x, 50], [x, 120]));
		}
		standing(p, 'house', 202, 0.95, 130, 44, true);
		coinStack(p, 38, 137, 17, p.cut.large ? 4 : 2, p.cut.large ? 7.5 : 14, true);
		for (const x of [38, 202]) {
			const pan = close(arc(x, 136, 33, 0, 180, 20));
			p.body(pan);
			p.shade(pan, 8, 0);
		}
	},

	farSight: (p: Plate) => {
		const course = (end: number): Line => sample((t) => [136 + 94 * t, 88 - 14 * t + (end - 74) * t ** 1.3], 0, 1, 24);
		const strands = p.cut.large ? 21 : 9;
		p.fine(Array.from({ length: strands }, (_, i) => course(10 + (i * 126) / (strands - 1))));
		p.line(course(10), course(136));
		p.cover(strip(course(44), p.cut.rim));
		p.mark(course(44));
		ridge(p, [[10, 186], [60, 176], [120, 184], [186, 170], [230, 184]]);
		ground(p);
		for (const [x, lean] of [[52, 0], [112, 0], [80, 0]]) p.body(poly([80, 112 + lean], [86, 112], [x + 4, floor], [x - 2, floor]));
		const tube = (line: Line) => spin(line, -17, 82, 104);
		p.body(tube(box(20, 97, 34, 18, 3)));
		p.body(tube(box(50, 93, 42, 26, 3)));
		const barrel = tube(box(88, 88, 46, 36, 3));
		p.body(barrel);
		p.shade(barrel, 10, -17);
		p.fine(...[56, 62, 80, 86].map((x) => tube(stroke([x, 95], [x, 117]))));
		p.body(tube(box(132, 84, 11, 44, 3)));
		p.body(oval(82, 116, 8));
		p.solid(oval(82, 116, 2.8));
		p.body(tube(box(13, 94, 9, 24, 3)));
	},

	curtainUp: (p: Plate) => {
		const beam = poly([104, 40], [136, 40], [196, 184], [44, 184]);
		p.fine(within(beam, spokes(120, -16, 20, 260, p.cut.large ? 90 : 36)));
		p.cover(oval(120, 120, 42));
		p.rim(oval(120, 120, 42));
		p.line(spokes(120, 120, 36, 39, p.cut.large ? 60 : 30));
		p.fine(oval(120, 120, 33));
		p.fine(lathework(120, 120, { inner: 14, outer: 31, lobes: 12, waves: 1, step: 4, swell: 6 }));
		p.markSolid(oval(120, 120, 9));
		for (const mirrored of [false, true]) {
			const drape: Line = close([[14, 30], [112, 30], ...spline([[112, 30], [98, 76], [62, 112], [44, 130]]), ...spline([[44, 130], [52, 160], [58, 192]]), [14, 192]]);
			const shape = mirrored ? flip(drape, 120) : drape;
			p.body(shape);
			const folds = p.cut.large ? 9 : 4;
			p.fine(...Array.from({ length: folds }, (_, i) => {
				const u = (i + 1) / (folds + 1);
				const fold = spline([[14 + 98 * u, 30], [14 + 84 * u, 76], [14 + 50 * u, 112], [14 + 30 * u, 131], [14 + 37 * u, 160], [14 + 44 * u, 192]]);
				return within(shape, [mirrored ? flip(fold, 120) : fold]);
			}));
			const tie = strip([[14, 127], [46, 133]], 4);
			p.body(mirrored ? flip(tie, 120) : tie);
		}
		const valance = close([[10, 14], [230, 14], [230, 34], ...Array.from({ length: 5 }, (_, i) => arc(208 - i * 44, 34, 22, 0, 180, 15)).flat(), [10, 34]]);
		p.body(valance);
		p.fine(...Array.from({ length: p.cut.large ? 3 : 1 }, (_, n) => Array.from({ length: 5 }, (_u, i) => arc(208 - i * 44, 32 - n * 5, 19, 10, 170, 12))));
		ground(p, 192, 112);
		p.body(box(20, 192, 200, 12, 2));
		p.fine(weave([[24, 198], [216, 198]], 3, 14, 3));
	},

	topHat: (p: Plate) => {
		medal(p, 120, 72, 64);
		p.cover(oval(120, 72, 32));
		const ribbon = (side: number) => spline([[120, 150], [120 + side * 30, 128], [120 + side * 62, 112], [120 + side * 78, 74], [120 + side * 58, 48], [120 + side * 64, 26]], false, 16);
		for (const side of [-1, 1]) {
			const wide = (t: number) => 3 + 6 * Math.sin(t * Math.PI);
			p.cover(strip(ribbon(side), wide));
			p.fine(weave(ribbon(side), wide, 7, p.cut.large ? 4 : 2));
		}
		coin(p, 120, 72, 27, true);
		const crown = close([[66, 146], [174, 146], ...spline([[174, 146], [164, 180], [162, 216]]), ...arc(120, 216, 42, 0, 180, 6), ...spline([[78, 216], [76, 180], [66, 146]])]);
		p.body(crown);
		p.shade(crown, 22);
		p.fine(...[0.86, 0.72, 0.5].slice(0, p.cut.large ? 3 : 1).map((u) => spline([[120 - 52 * u, 160], [120 - 44 * u, 184], [120 - 42 * u, 216]])));
		const ribbonBand = close([[70, 158], [170, 158], [165, 176], [75, 176]]);
		p.body(ribbonBand);
		p.fine(weave([[74, 167], [166, 167]], 6, 8, 3));
		p.body(oval(120, 146, 88, 15));
		p.body(oval(120, 144, 54, 8));
		p.fine(within(oval(120, 144, 54, 8), ruled(box(66, 134, 108, 20), p.cut.gap * 0.7)));
		p.cover(poly([104, 138], [136, 138], [136, 118], [104, 118]), 0);
		p.fine(...[-22, -11, 0, 11, 22].map((x) => stroke([120 + x, 140], [120 + x * 0.8, 106])));
	},

	theMailbox: (p: Plate) => {
		sky(p);
		cloud(p, 60, 62, 52);
		bird(p, 176, 48, 12);
		ridge(p, [[10, 168], [60, 150], [130, 168], [190, 146], [230, 164]]);
		ground(p);
		p.body(box(112, 138, 15, floor - 138));
		p.shade(box(112, 138, 15, floor - 138), 6, 0);
		const letter = spin(box(36, 98, 50, 34, 2), -8, 70, 120);
		p.body(letter);
		p.fine(within(letter, [spin(stroke([36, 98], [61, 117], [86, 98]), -8, 70, 120)]));
		const barrel = close([[74, 142], [74, 104], ...arc(98, 104, 24, 180, 270), ...arc(166, 104, 24, 270, 360), [190, 142]]);
		p.body(barrel);
		p.fine(...Array.from({ length: p.cut.large ? 10 : 4 }, (_, i) => {
			const y = 84 + (i * 56) / (p.cut.large ? 10 : 4);
			return within(barrel, [stroke([128, y], [200, y])]);
		}));
		const mouth = close([[74, 142], [74, 104], ...arc(98, 104, 24, 180, 360), [122, 142]]);
		p.body(mouth);
		p.fence(mouth);
		p.body(box(68, 139, 128, 7, 2));
		p.cover(letter);
		p.body(letter);
		p.line(spin(stroke([37, 99], [61, 117], [85, 99]), -8, 70, 120));
		const arm = box(150, 62, 7, 48, 1.5);
		const sign = box(150, 58, 30, 19, 2);
		p.cover(arm);
		p.cover(sign);
		p.markSolid(poly([150, 58], [181, 58], [181, 78], [157, 78], [157, 110], [150, 110]));
		for (let i = 0; i < (p.cut.large ? 6 : 3); i++) {
			const x = 136 + i * (p.cut.large ? 9 : 16);
			p.line(spline([[x, floor], [x + 2, floor - 10], [x + 5, floor - 15]]), spline([[x, floor], [x - 2, floor - 8], [x - 5, floor - 11]]));
		}
	},

	takingASlice: (p: Plate) => {
		ripples(p, 116, 116, 84);
		const crimp = (x: number, y: number, from: number, to: number) => sample((degrees) => {
			const a = (degrees / 360) * turn;
			const r = 76 + 3.4 * Math.cos(36 * a);
			return [x + r * Math.cos(a), y + r * Math.sin(a)];
		}, from, to, Math.round(Math.abs(to - from) * 1.2));
		const serve = (x: number, y: number, from: number, to: number, marked: boolean) => {
			const ink = marked ? p.markFine : p.fine;
			const crust = close([...crimp(x, y, from, to), [x, y]]);
			(marked ? p.markBody : p.body)(crust);
			const filling = close([...arc(x, y, 63, from, to), [x, y]]);
			(marked ? p.markLine : p.line)(within(crust, [arc(x, y, 63, from, to)]));
			ink(within(crust, spokes(x, y, 65, 72, p.cut.large ? 108 : 54)));
			for (const lean of [-28, 62]) {
				const laths = ruled(oval(x, y, 62), p.cut.gap * (p.cut.large ? 3.6 : 2.6), { lean });
				ink(within(filling, laths), within(filling, laths.map((lath) => beside(lath, p.cut.gap * 0.9, 2))));
			}
		};
		serve(112, 118, 4, 310, false);
		serve(124, 103, -50, 4, true);
	},

	theYear: (p: Plate) => {
		ripples(p, 120, 112, 30);
		p.cover(oval(120, 112, 34));
		p.line(spokes(120, 112, 25, (i) => (i % 2 === 0 ? 34 : 30), p.cut.large ? 32 : 16));
		p.rim(oval(120, 112, 20));
		p.fine(twist(120, 112, 14, 4, 9, 3));
		const orbit = (radius: number) => p.rim(oval(120, 112, radius));
		p.cover(strip(oval(120, 112, 76), 16), 0);
		orbit(92);
		orbit(60);
		const months = Array.from({ length: 12 }, (_, i) => -90 + i * 30);
		months.forEach((at, i) => {
			const [x, y] = arc(120, 112, 76, at, at + 1)[0];
			const face = oval(x, y, 12.5);
			if (i === 9) {
				p.markSolid(face);
				return;
			}
			p.line(face);
			const dark = close([...arc(x, y, 12.5, 90, 270), ...arc(x, y, 12.5 * Math.cos((i / 12) * turn), -90, -270, 12.5).map(([px, py]): Point => [px, py])]);
			if (i > 0) p.fine(within(oval(x, y, 11.5), ruled(dark, p.cut.gap * 0.62)));
		});
	},

	monthAfterMonth: (p: Plate) => {
		night(p);
		const phases = [0.9, 0.55, 0, -0.55, -0.9];
		phases.forEach((phase, i) => {
			const at = 205 + i * 32.5;
			const [x, y] = arc(120, 128, 84, at, at + 1)[0];
			const r = i === 2 ? 23 : 15;
			p.cover(oval(x, y, r + p.cut.gap * 0.5));
			if (i === 2) {
				p.mark(oval(x, y, r));
				p.markFine(lathework(x, y, { inner: 6, outer: r - 3, lobes: 9, waves: 1, step: 3, swell: 4 }));
				return;
			}
			p.rim(oval(x, y, r));
			const shaded = close([...arc(x, y, r, 90, phase > 0 ? 270 : -90), ...sample((t) => [x + r * (1 - Math.abs(phase)) * (phase > 0 ? -1 : 1) * Math.cos(t) * 0.6, y - r * Math.sin(t)], Math.PI / 2, -Math.PI / 2, 20)]);
			p.fine(ruled(shaded, p.cut.gap * 0.62));
		});
		ridge(p, [[16, 150], [62, 128], [112, 152], [170, 124], [226, 152]]);
		ridge(p, [[8, 182], [70, 158], [130, 178], [186, 160], [232, 184]], floor, { contours: 5 });
		ground(p);
		pine(p, 42, floor, 50);
		pine(p, 64, floor, 36);
		standing(p, 'house', 170, 1, floor, 44, true);
	},
};
