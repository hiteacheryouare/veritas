import { arc, box, close, flip, grow, oval, poly, sample, spin, spline, stroke, within, type Line } from '../geometry.ts';
import { marks } from '../marks.ts';
import { turn, type Point } from '../path.ts';
import { lathework, rings, ruled, spokes, strip, twist, weave } from '../patterns.ts';
import { placed, type Plate } from '../plate.ts';
import { burst, crescent, flame, heart, leaf } from '../props.ts';
import { bird, floor, glow, ground, night, pine, ridge, ripples, sea, sky, waves, wreath } from '../scenery.ts';
import { standing } from './shared.ts';

export const seasons = {
	firstBlossom: (p: Plate) => {
		ripples(p, 120, 110, 26);
		const bough = spline([[10, 190], [60, 168], [104, 130], [150, 108], [206, 58]], false, 16);
		p.body(strip(bough, (t) => 8.5 - 6 * t));
		for (const [points, half] of [[[[96, 136], [84, 104], [92, 72]], 3.4], [[[146, 110], [172, 120], [196, 140]], 3]] as [Line, number][]) p.body(strip(spline(points), (t) => half - t * 1.6));
		for (const [x, y, by] of [[92, 62, 1.5], [204, 52, 1.1], [198, 148, 1.2], [54, 166, 1], [144, 104, 2.1]]) {
			p.cover(oval(x, y, 19 * by));
			marks.blossom(placed(p, x - 24 * by, y - 25 * by, by, by < 2));
		}
		for (const [x, y, lean] of [[72, 196, 20], [130, 192, -30], [170, 208, 50]]) p.body(spin(oval(x, y, 7, 4), lean, x, y));
	},

	summerSail: (p: Plate) => {
		sky(p);
		const sun = oval(70, 74, 25);
		p.cover(oval(70, 74, 42), 0);
		p.line(spokes(70, 74, 31, (i) => (i % 2 === 0 ? 42 : 36), p.cut.large ? 32 : 14));
		p.rim(sun);
		p.fine(twist(70, 74, 15, 5, 9, 3));
		bird(p, 198, 74, 10);
		sea(p, 166);
		const by = 3.1;
		marks.sailboat(placed(p, 138 - 24 * by, 190 - 43 * by, by));
		p.cover(box(56, 184, 170, 42), 0);
		p.fine(...Array.from({ length: p.cut.large ? 7 : 3 }, (_, i) => waves(30 + i * 8, 214 - i * 8, 185 + i * p.cut.gap * 1.25, 1.7, 34 + i * 4)));
	},

	fallingLeaves: (p: Plate) => {
		sky(p);
		ridge(p, [[10, 180], [70, 168], [130, 180], [190, 164], [230, 180]], floor, { contours: 4 });
		ground(p);
		p.body(close([...spline([[88, floor], [104, 180], [106, 150], [100, 104]]), ...spline([[130, 104], [124, 150], [126, 180], [144, floor]])]));
		p.fine(...[108, 114, 120].map((x) => spline([[x, 190], [x + 1, 166], [x - 1, 146]])));
		const crown = (x: number, y: number, r: number) => {
			const shape = sample((t) => {
				const ruffle = r * (1 + 0.14 * Math.abs(Math.sin(4.5 * t)));
				return [x + ruffle * Math.cos(t), y + ruffle * 0.84 * Math.sin(t)];
			}, 0, turn, 126);
			p.body(shape);
			p.fence(shape);
			p.shade(shape, r * 0.45);
		};
		crown(74, 104, 34);
		crown(160, 100, 36);
		crown(116, 72, 46);
		for (const [x, y] of [[96, 60], [124, 52], [140, 78], [66, 96], [168, 92], [104, 88]]) p.fine(arc(x, y, 9, 190, 340));
		for (const [x, y, lean] of [[52, 158, 30], [184, 152, 130], [200, 176, 60], [72, 182, -10]]) leaf(p, x, y, 18, lean, 5, { bend: 2 });
		leaf(p, 152, 158, 24, 24, 6.5, { marked: true, bend: 3 });
	},

	quietSnow: (p: Plate) => {
		night(p);
		const moon = crescent(160, 62, 20, -20);
		p.cover(grow(moon, p.cut.gap * 0.5));
		p.rim(moon);
		const flakes = [[52, 74], [84, 46], [112, 86], [128, 40], [196, 96], [40, 112], [88, 112], [148, 106], [180, 128]];
		flakes.forEach(([x, y], i) => {
			const by = i % 3 === 0 ? 8 : 5.5;
			p.cover(oval(x, y, by + p.cut.gap * 0.3), 0);
			p.line(...[0, 60, 120].map((lean) => spin(stroke([x - by, y], [x + by, y]), lean, x, y)));
		});
		const drift = (points: Line, contours: number) => ridge(p, points, floor, { contours });
		drift([[16, 158], [64, 138], [124, 158], [182, 134], [226, 156]], 3);
		pine(p, 52, 170, 66);
		pine(p, 82, 174, 46);
		drift([[8, 184], [74, 166], [140, 182], [196, 168], [232, 186]], 3);
		standing(p, 'house', 150, 1.35, 192);
		pine(p, 206, 196, 88);
		ground(p);
	},

	midnight: (p: Plate) => {
		night(p);
		const shell = (x: number, y: number, r: number, count: number, marked = false) => {
			p.cover(oval(x, y, r + p.cut.gap), 0);
			burst(p, x, y, r, count, { marked });
			if (p.cut.large) (marked ? p.markFine : p.fine)(spokes(x, y, r * 0.3, r * 0.56, count, -90 + 180 / count));
		};
		shell(74, 78, 34, p.cut.large ? 28 : 14);
		shell(184, 92, 24, p.cut.large ? 20 : 10);
		shell(132, 56, 30, p.cut.large ? 24 : 12, true);
		[[24, 32, 24], [50, 52, 20], [72, 38, 24], [144, 42, 26], [172, 60, 20], [194, 34, 24]].forEach(([x, height, width], i) => {
			const block = box(x, floor - height, width, height);
			p.body(block);
			p.tone(block, i % 2 === 0 ? 0 : 90);
		});
		const tower = box(102, 124, 36, floor - 124);
		p.body(tower);
		p.shade(tower, 9, 0);
		p.body(poly([98, 124], [120, 98], [142, 124]));
		p.body(oval(120, 144, 13));
		p.fine(spokes(120, 144, 9.5, 11.5, 12));
		p.rim(stroke([120, 144], [120, 135]), stroke([120, 143], [122, 137]));
		ground(p);
	},

	lanternNight: (p: Plate) => {
		night(p);
		const moon = oval(166, 66, 30);
		p.cover(oval(166, 66, 30 + p.cut.gap * 0.6));
		p.rim(moon);
		p.fine(...[[158, 58, 6], [176, 72, 8], [160, 80, 4]].map(([x, y, r]) => oval(x, y, r)));
		const bat = (x: number, y: number, by: number) => {
			const half: Line = [[0, -3], [3, -6], [4, -2], [14, -8], [24, -2], [18, 0], [14, 4], [9, 1], [4, 6], [0, 8]];
			const shape = close([...half.map(([px, py]): Point => [x + px * by, y + py * by]), ...half.map(([px, py]): Point => [x - px * by, y + py * by]).toReversed()]);
			p.cover(shape);
			p.solid(shape);
		};
		bat(70, 62, 1);
		bat(112, 42, 0.66);
		ridge(p, [[10, 176], [70, 160], [140, 176], [230, 158]], floor, { contours: 4 });
		ground(p);
		const by = 2.9;
		marks.pumpkin(placed(p, 104 - 24 * by, 206 - 43 * by, by));
		marks.pumpkin(placed(p, 190 - 24 * 1.3, 205 - 43 * 1.3, 1.3, true));
	},

	harvest: (p: Plate) => {
		glow(p, 120, 110, 24);
		ridge(p, [[10, 172], [64, 154], [124, 170], [180, 150], [230, 170]]);
		ground(p);
		const by = 3.9;
		marks.wheat(placed(p, 104 - 24 * by, 196 - 45 * by, by));
		const gourd = (x: number, r: number) => {
			for (const [dx, rx] of [[-0.55, 0.5], [0.55, 0.5], [-0.28, 0.5], [0.28, 0.5], [0, 0.42]]) {
				const lobe = oval(x + dx * r, 204 - r * 0.7, rx * r, r * 0.72);
				p.body(lobe);
				if (dx > 0) p.shade(lobe, r * 0.2, 0);
			}
			p.body(strip(spline([[x, 204 - r * 1.38], [x + r * 0.05, 204 - r * 1.62], [x + r * 0.24, 204 - r * 1.78]]), r * 0.08));
		};
		gourd(176, 34);
		gourd(48, 22);
	},

	candleInTheWindow: (p: Plate) => {
		const panes = box(44, 24, 152, 160, 2);
		p.body(panes);
		p.fine(ruled(panes, p.cut.gap * 0.8));
		p.cover(oval(120, 92, 40), 0);
		p.fine(spokes(120, 92, 26, (i) => (i % 2 === 0 ? 40 : 34), p.cut.large ? 48 : 20));
		const flakes = [[62, 46], [88, 70], [66, 98], [156, 44], [178, 72], [172, 112], [84, 36], [60, 136], [180, 142]];
		for (const [x, y] of flakes) {
			p.cover(oval(x, y, 6), 0);
			p.line(...[0, 60, 120].map((lean) => spin(stroke([x - 4.4, y], [x + 4.4, y]), lean, x, y)));
		}
		for (const bar of [box(44, 100, 152, 6), box(117, 24, 6, 160)]) {
			p.cover(bar, 0);
			p.rim(bar);
		}
		for (const mirrored of [false, true]) {
			const drape = close([[28, 18], [92, 18], ...spline([[92, 18], [78, 72], [46, 112]]), ...spline([[46, 112], [52, 150], [50, 186]]), [28, 186]]);
			const shape = mirrored ? flip(drape, 120) : drape;
			p.body(shape);
			const folds = p.cut.large ? 6 : 2;
			p.fine(...Array.from({ length: folds }, (_, i) => {
				const u = (i + 1) / (folds + 1);
				const fold = spline([[28 + 64 * u, 18], [28 + 50 * u, 72], [28 + 18 * u, 112], [28 + 24 * u, 150], [28 + 22 * u, 186]]);
				return within(shape, [mirrored ? flip(fold, 120) : fold]);
			}));
		}
		p.body(box(20, 12, 200, 9, 4));
		p.body(box(22, 184, 196, 12, 2));
		const taper = box(110, 126, 20, 50, 2);
		p.body(taper);
		p.shade(taper, 7, 0);
		p.body(close([...spline([[90, 172], [98, 182], [120, 184], [142, 182], [150, 172]])]));
		p.line(stroke([120, 126], [120, 119]));
		p.cover(flame(120, 120, 34));
		p.markSolid(flame(120, 120, 34));
		ground(p, 196, 104);
	},

	anotherYear: (p: Plate) => {
		glow(p, 120, 70, 22);
		ground(p, 206);
		p.body(box(112, 176, 16, 26));
		p.body(close(arc(120, 206, 48, 180, 360, 9)));
		p.body(oval(120, 176, 94, 12));
		const tier = (x: number, y: number, width: number, height: number) => {
			const body = box(x, y, width, height, 5);
			p.body(body);
			p.fine(weave([[x + 4, y + height - 11], [x + width - 4, y + height - 11]], 7, width / 16, p.cut.large ? 4 : 2));
			p.line(stroke([x, y + height - 20], [x + width, y + height - 20]));
			const icing = close([[x + 2, y + 2], [x + width - 2, y + 2], ...sample((t) => [x + width - width * t, y + 12 + 5 * Math.cos((t * turn * width) / 20)], 0, 1, 90)]);
			p.cover(icing, 0);
			p.rim(icing);
		};
		tier(46, 126, 148, 48);
		tier(74, 82, 92, 46);
		const taper = box(115, 50, 10, 32, 1.5);
		p.body(taper);
		p.fine(within(taper, ruled(taper, p.cut.gap, { lean: -35 })));
		p.line(stroke([120, 50], [120, 45]));
		p.cover(flame(120, 45, 26), 1);
		p.markSolid(flame(120, 45, 26));
	},

	twoHearts: (p: Plate) => {
		wreath(p);
		const far = heart(150, 120, 46);
		p.body(far);
		p.fine(heart(150, 120, 42), within(heart(150, 120, 38), rings(150, 112, 8, 70, p.cut.gap * 1.1)));
		const near = heart(98, 112, 54);
		p.markBody(near);
		p.markFine(heart(98, 112, 50), within(heart(98, 112, 45.5), lathework(98, 106, { inner: 15, outer: 60, lobes: 18, waves: 1, step: 6, swell: 10 })));
	},
};
