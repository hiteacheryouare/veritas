import { arc, box, close, oval, sample, spline, within, type Line } from './geometry.ts';
import { turn, type Point } from './path.ts';
import { lathework, rings, ruled, spokes, twist } from './patterns.ts';
import type { Plate } from './plate.ts';

export const middle = { x: 120, y: 110 };
export const reach = 94;
export const floor = 198;

export const disc = oval(middle.x, middle.y, reach);

export const sky = (p: Plate, pitch = 1) => p.fine(ruled(disc, p.cut.gap * 0.85 * pitch, { widen: p.cut.gap * 0.045 }));

export const night = (p: Plate) => p.fine(ruled(disc, p.cut.gap * 0.72));

export const glow = (p: Plate, x = middle.x, y = middle.y, from = 40) => {
	const count = p.cut.large ? 120 : 48;
	p.fine(spokes(x, y, from, 240, count).flatMap((ray, i) => within(i % 2 === 0 ? disc : oval(middle.x, middle.y, reach - p.cut.gap * 2.2), [ray])));
};

export const wreath = (p: Plate) => {
	if (p.cut.large) p.fine(oval(middle.x, middle.y, reach), twist(middle.x, middle.y, reach - 8, 6, 36, 4), oval(middle.x, middle.y, reach - 16));
	else p.fine(oval(middle.x, middle.y, reach), twist(middle.x, middle.y, reach - 9, 7, 18, 2));
};

export const medal = (p: Plate, x = middle.x, y = middle.y, outer = reach) => {
	p.fine(oval(x, y, outer));
	p.fine(lathework(x, y, p.cut.large
		? { inner: outer * 0.62, outer: outer - 5, lobes: 20, waves: 1, step: 5, swell: outer * 0.1 }
		: { inner: outer * 0.6, outer: outer - 8, lobes: 12, waves: 1, step: 6, swell: outer * 0.08 }));
};

export const ripples = (p: Plate, x = middle.x, y = middle.y, from = 20) => p.fine(rings(x, y, from, reach, p.cut.gap * 1.25));

export const ground = (p: Plate, y = floor, half = 108) => {
	const rows = p.cut.large ? 5 : 2;
	p.cover(box(0, y, 240, 42), 0);
	p.rim([[middle.x - half, y], [middle.x + half, y]] as Line);
	p.fine(Array.from({ length: rows }, (_, i): Line => {
		const wide = half * Math.cos(((i + 1) / (rows + 1)) * 1.45) ;
		const lean = (i % 2 === 0 ? 1 : -1) * half * 0.05;
		return [[middle.x - wide + lean, y + p.cut.gap * (i + 1.1)], [middle.x + wide + lean, y + p.cut.gap * (i + 1.1)]];
	}));
};

export const sea = (p: Plate, top: number, bottom = 222, half = 106) => {
	p.cover(box(0, top, 240, 240 - top), 0);
	const rows: Line[] = [];
	let [y, step] = [top, p.cut.gap * 0.8];
	for (let i = 0; y <= bottom; i++) {
		const t = (y - top) / (bottom - top);
		const wide = half * Math.sqrt(1 - (t * 0.94) ** 2);
		const high = (p.cut.large ? 0.5 : 0.8) + t * 2.1;
		const row = sample((x) => [x, y + (i === 0 ? 0 : high * Math.sin((x / (26 + t * 26)) * turn + i * 2.1))], middle.x - wide, middle.x + wide, 90);
		rows.push(row);
		y += step;
		step += p.cut.gap * 0.09;
	}
	p.line(rows[0]);
	p.fine(rows.slice(1));
};

export const ridge = (p: Plate, points: Line, base = floor, { contours = 7, smooth = true } = {}) => {
	const crest = smooth ? spline(points) : points;
	const shape = close([...crest, [crest.at(-1)![0], base], [crest[0][0], base]]);
	p.cover(shape);
	const top = Math.min(...crest.map(([, y]) => y));
	const count = p.cut.large ? contours : Math.ceil(contours / 3);
	p.fine(...Array.from({ length: count }, (_, i) => {
		const t = (i + 1) / (count + 1);
		return within(shape, [crest.map(([x, y]): Point => [x, y + (base - top) * 0.1 * t + (base - y) * t ** 1.15])]);
	}));
	p.rim(crest);
	return shape;
};

export const cloud = (p: Plate, x: number, y: number, width: number) => {
	const puffs = [[-0.3, -0.02, 0.17], [-0.06, -0.12, 0.22], [0.2, -0.05, 0.18]];
	const top = sample((t) => {
		const at = x - width / 2 + width * t;
		const lift = Math.max(0, ...puffs.map(([dx, dy, r]) => {
			const off = (at - x) / width - dx;
			return off ** 2 < r ** 2 ? Math.sqrt(r ** 2 - off ** 2) - dy : 0;
		}));
		return [at, y - lift * width];
	}, 0, 1, 60);
	p.cover(close(top));
	p.line(top);
	if (p.cut.large) p.fine([[x - width * 0.34, y + p.cut.gap * 0.2], [x + width * 0.3, y + p.cut.gap * 0.2]] as Line);
};

export const pine = (p: Plate, x: number, base: number, height: number) => {
	p.body(box(x - height * 0.045, base - height * 0.14, height * 0.09, height * 0.14));
	const tiers = [[0.42, 0.9, 0.3], [0.2, 0.64, 0.24], [0, 0.38, 0.17]];
	for (const [top, bottom, half] of tiers) {
		const tier = close([[x, base - height * (1 - top)], ...arc(x, base - height * (1.04 - bottom), height * half, 0, 180, height * 0.06)]);
		p.body(tier);
		p.shade(tier, height * 0.09, 0);
	}
};

export const roundTree = (p: Plate, x: number, base: number, height: number) => {
	p.body(box(x - height * 0.05, base - height * 0.4, height * 0.1, height * 0.4));
	const crown = sample((t) => {
		const r = height * (0.29 + 0.05 * Math.abs(Math.sin(3.5 * t)));
		return [x + r * Math.cos(t), base - height * 0.68 + r * 1.05 * Math.sin(t)];
	}, 0, turn, 98);
	p.body(crown);
	p.shade(crown, height * 0.16);
};

export const bird = (p: Plate, x: number, y: number, size: number) =>
	p.line(...[-1, 1].map((side) => spline([[x, y], [x + side * size * 0.4, y - size * 0.34], [x + side * size, y - size * 0.1]])));

export const waves = (x0: number, x1: number, y: number, high: number, long: number): Line =>
	sample((x) => [x, y + high * Math.sin((x / long) * turn)], x0, x1, Math.ceil((x1 - x0) / 2));
