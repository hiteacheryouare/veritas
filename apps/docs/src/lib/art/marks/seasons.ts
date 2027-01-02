import { arc, box, close, oval, poly, sample, shift, spin, spline, star, stroke, within, type Line } from '../geometry.ts';
import { turn, type Point } from '../path.ts';
import { rings, spokes, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { band, bow, burst, crescent, flame, heart, leaf, leafShape } from '../props.ts';

export const seasons = {
	blossom: (p: Plate) => {
		for (let i = 0; i < 5; i++) {
			const petal = spin(spline([[24, 22], [16.5, 14], [18, 5.5], [23, 6.5], [24, 8], [25, 6.5], [30, 5.5], [31.5, 14]], true), i * 72, 24, 25);
			p.body(petal);
			if (p.cut.large) p.fine(...[-9, 0, 9].map((lean) => spin(stroke([24, 18.5], [24, 13 + Math.abs(lean) * 0.15]), i * 72 + lean, 24, 25)));
		}
		const core = oval(24, 25, 4.2);
		p.cover(core);
		p.markSolid(core);
	},

	sun: (p: Plate) => {
		p.line(spokes(24, 24, 15, (i) => (i % 2 === 0 ? 22 : 18.6), p.cut.large ? 32 : 12));
		p.rim(oval(24, 24, 11.6));
		if (p.cut.large) p.fine(twist(24, 24, 7.6, 2.4, 9, 3));
		p.markSolid(oval(24, 24, p.cut.large ? 3.6 : 5));
	},

	leaf: (p: Plate) => {
		const { spine, shape } = leafShape(10, 40, 40, -50, 13, -3);
		p.body(shape);
		const veins = p.cut.large ? 6 : 3;
		for (const side of [-1, 1]) {
			p.fine(within(shape, Array.from({ length: veins }, (_, i) => {
				const [x, y] = spine[Math.round(2 + (i * 9) / veins)];
				return spin(spline([[x, y], [x + 9, y + side * 2.5], [x + 18, y + side * 8]]), -50 + side * 24, x, y);
			})));
		}
		p.mark([[6, 44], ...spine.slice(0, -2)] as Line);
	},

	snowflake: (p: Plate) => {
		const arms = Array.from({ length: 6 }, (_, i) => i * 60);
		p.rim(...arms.map((lean) => spin(stroke([24, 19], [24, 3.5]), lean, 24, 24)));
		const barbs = p.cut.large ? [[14, 4.5], [9.5, 5]] : [[10.5, 5]];
		p.line(...arms.flatMap((lean) => barbs.map(([y, reach]) => spin(stroke([24 - reach, y - reach * 0.7], [24, y], [24 + reach, y - reach * 0.7]), lean, 24, 24))));
		p.markSolid(star(24, 24, 4.6, 4, 6));
	},

	fireworks: (p: Plate) => {
		burst(p, 20, 20, 14, p.cut.large ? 20 : 10);
		p.cover(oval(37, 36, 9.5), 0);
		burst(p, 37, 36, 6.5, p.cut.large ? 10 : 6, { marked: true });
	},

	pumpkin: (p: Plate) => {
		for (const [x, rx] of [[13, 9.5], [35, 9.5], [18, 9], [30, 9], [24, 8.5]]) {
			const lobe = oval(x, 28, rx, x === 24 ? 15.4 : 14.4);
			p.body(lobe);
			if (p.cut.large && x !== 24) p.fine(within(lobe, [oval(x - Math.sign(x - 24) * 2.2, 28, rx, 13)]));
		}
		p.markBody(poly([22, 13.5], [26, 13.5], [26.5, 8], [30, 5.5], [27.5, 3.8], [22.5, 7]));
		p.cover(box(13.5, 25, 21, 7), 0);
		const face = [poly([13, 27], [20, 27], [17, 20.5]), poly([35, 27], [28, 27], [31, 20.5]), close([...arc(24, 30.5, 11.5, 0, 180, 8.5), [18.5, 32.5], [21, 30.5], [24, 32.5], [27, 30.5], [29.5, 32.5]])];
		for (const hole of face) {
			p.cover(hole, p.cut.large ? 1 : 0.6);
			p.solid(hole);
		}
	},

	wheat: (p: Plate) => {
		const stalk = (top: Point, foot: Point, bend: number) => {
			const spine = spline([foot, [(foot[0] + top[0]) / 2 + bend, (foot[1] + top[1]) / 2], top]);
			p.line(spine);
			const lean = (Math.atan2(top[1] - spine.at(-6)![1], top[0] - spine.at(-6)![0]) / turn) * 360;
			const grains = p.cut.large ? 4 : 2;
			for (let i = 0; i < grains; i++) {
				const [x, y] = spine.at(-1 - i * (p.cut.large ? 3 : 4))!;
				for (const side of [-1, 1]) leaf(p, x, y, p.cut.large ? 6 : 7.5, lean + side * 38, p.cut.large ? 1.6 : 1.9, { veins: false });
			}
			leaf(p, ...spine.at(-1)!, p.cut.large ? 6 : 7, lean, p.cut.large ? 1.6 : 1.9, { veins: false });
		};
		stalk([9, 12], [28, 45], 1);
		stalk([39, 12], [20, 45], -1);
		stalk([24, 9], [24, 45], 0);
		const tie = box(19.5, 33, 9, p.cut.large ? 3.6 : 5, 1.6);
		p.cover(tie);
		p.markSolid(tie);
	},

	present: (p: Plate) => {
		const parcel = box(7, 22, 34, 22, 2);
		p.body(parcel);
		if (p.cut.large) p.tone(parcel, 45);
		band(p, [[24, 22], [24, 44]], 3);
		p.body(box(4, 15, 40, 8.5, 2));
		bow(p, 24, 13, 9.5);
	},

	evergreen: (p: Plate) => {
		p.body(box(21, 38, 6, 6, 0.5));
		for (const [top, bottom, half] of [[22, 39, 17], [14, 29, 13.5], [7, 19.5, 9.5]]) {
			const tier = close([[24, top], ...arc(24, bottom - 3, half, 0, 180, 3.4)]);
			p.body(tier);
			p.shade(tier, 5, 0);
		}
		const top = star(24, 6.5, 5, 2.1, 5);
		p.cover(top, 0.8);
		p.markSolid(top);
	},

	candle: (p: Plate) => {
		p.fine(spokes(24, 15, 10.5, (i) => (i % 2 === 0 ? 14.4 : 12.6), p.cut.large ? 15 : 7, 180, p.cut.large ? 193 : 210));
		band(p, arc(37, 39.5, 4.6, -130, 130), 1.2);
		const taper = box(18.5, 21, 11, 19, 1.5);
		p.body(taper);
		p.shade(taper, 4.5, 0);
		p.body(close([...spline([[7, 37.5], [10.5, 43], [18, 44.5], [30, 44.5], [37.5, 43], [41, 37.5]])]));
		p.line(stroke([24, 21], [24, 17.5]));
		p.markSolid(flame(24, 18, 12));
	},

	cake: (p: Plate) => {
		const low = box(6, 27, 36, 14, 2.5);
		p.body(low);
		if (p.cut.large) p.fine(weave([[7.5, 36.2], [40.5, 36.2]], 2.6, 7, 3));
		p.line(sample((t) => [6 + 36 * t, 30.5 + 1.9 * Math.cos(t * turn * 5)], 0, 1, 60));
		const high = box(13, 17, 22, 10, 2);
		p.body(high);
		p.shade(high, 4, 0);
		p.rim(stroke([3, 43.5], [45, 43.5]));
		p.rim(stroke([24, 17], [24, 11.5]));
		p.markSolid(flame(24, 10.5, 7.5));
	},

	heart: (p: Plate) => {
		const whole = heart(24, 23, 20);
		p.body(whole);
		if (p.cut.large) p.fine(heart(24, 23, 16.5));
		p.shade(whole, 5);
		const core = heart(24, 23, p.cut.large ? 8 : 9);
		p.cover(core);
		p.markSolid(core);
	},

	clover: (p: Plate) => {
		p.rim(spline([[24, 24], [25.5, 34], [31, 44]]));
		[45, 135, 225, 315].forEach((lean, i) => {
			const lobe = spin(shift(heart(24, 24, 9.4), 0, -11.4), lean, 24, 22);
			(i === 0 ? p.markBody : p.body)(lobe);
			if (p.cut.large) (i === 0 ? p.markFine : p.fine)(spin(stroke([24, 18], [24, 11]), lean, 24, 22));
		});
	},

	moon: (p: Plate) => {
		const shape = crescent(21, 25, 19);
		p.body(shape);
		p.fine(within(shape, rings(21 + 19 * 0.52 * Math.cos(-Math.PI / 6), 25 + 19 * 0.52 * Math.sin(-Math.PI / 6), 19 * 0.776 + p.cut.gap, 30, p.cut.gap)));
		p.markSolid(star(36, 13, 7, 2.6, 5));
	},
};
