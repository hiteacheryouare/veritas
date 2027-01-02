import { arc, box, close, oval, poly, sample, spin, spline, within, type Line } from './geometry.ts';
import { polar, turn, type Point } from './path.ts';
import { beside, rose, ruled, spokes, strip, twist } from './patterns.ts';
import type { Plate } from './plate.ts';

type Half = number | ((t: number) => number);

export const coin = (p: Plate, x: number, y: number, r: number, marked = false) => {
	const gap = p.cut.gap;
	(marked ? p.markBody : p.body)(oval(x, y, r));
	const engrave = marked ? p.markFine : p.fine;
	if (r > gap * 2.4) engrave(oval(x, y, r - gap * 0.9));
	if (r > gap * 3.2) engrave(rose(x, y, r - gap * 1.6, 8, 0.2));
	else if (r > gap * 2.4) engrave(oval(x, y, r * 0.28));
};

export const coinEdge = (x: number, y: number, rx: number, ry: number, height: number): Line =>
	close([...arc(x, y, rx, 180, 360, ry), ...arc(x, y + height, rx, 0, 180, ry)]);

export const coinStack = (p: Plate, x: number, base: number, rx: number, count: number, height: number, topMarked = false) => {
	const ry = rx * 0.3;
	for (let i = 0; i < count; i++) {
		const y = base - ry - height * (i + 1);
		const last = i === count - 1;
		const ink = last && topMarked ? p.markBody : p.body;
		ink(coinEdge(x, y, rx, ry, height));
		if (p.cut.large) {
			const reeds = Math.round((rx * 2) / p.cut.gap);
			p.fine(Array.from({ length: reeds - 1 }, (_, n): Line => {
				const u = ((n + 1) / reeds) * 2 - 1;
				const edge = y + ry * Math.sqrt(1 - u * u);
				return [[x + u * rx, edge + height * 0.25], [x + u * rx, edge + height * 0.8]];
			}).filter(() => height > p.cut.gap * 1.2));
		}
		if (last) (topMarked ? p.mark : p.rim)(arc(x, y, rx, 0, 180, ry));
		if (last && p.cut.large) (topMarked ? p.markFine : p.fine)(oval(x, y, rx * 0.66, ry * 0.6));
	}
};

interface Envelope {
	seal?: boolean;
	tone?: boolean;
}

export const envelope = (p: Plate, x: number, y: number, width: number, height: number, { seal = true, tone = true }: Envelope = {}) => {
	const [middle, tip] = [x + width / 2, y + height * 0.56];
	const shape = box(x, y, width, height, Math.min(width, height) * 0.1);
	const pocket = poly([x, y + height], [x, y], [middle, tip], [x + width, y], [x + width, y + height]);
	p.cover(shape);
	if (tone) p.fine(within(shape, ruled(pocket, p.cut.gap, { from: 0.9 })));
	p.rim(shape);
	p.cover(poly([x, y], [x + width, y], [middle, tip]), 0);
	p.rim(shape, [[x + width * 0.02, y + height * 0.03], [middle, tip], [x + width * 0.98, y + height * 0.03]]);
	if (!seal) return;
	const r = Math.min(width, height) * 0.19;
	const wax = sample((t) => [middle + Math.cos(t) * (r + r * 0.07 * Math.cos(10 * t)), tip + Math.sin(t) * (r + r * 0.07 * Math.cos(10 * t))], 0, turn, 80);
	p.cover(wax);
	p.markSolid(wax);
};

interface Card {
	lean?: number;
	fill?: (face: Line) => Line[];
	marked?: boolean;
}

export const card = (p: Plate, x: number, y: number, width: number, height: number, { lean = 0, fill, marked = false }: Card = {}) => {
	const face = spin(box(x, y, width, height, height * 0.13), lean, x + width / 2, y + height / 2);
	(marked ? p.markBody : p.body)(face, fill ? within(face, fill(face)) : []);
	return face;
};

export const leafShape = (x: number, y: number, length: number, angle: number, width: number, bend = 0) => {
	const spine = spin(sample((t) => [x + length * t, y + bend * Math.sin(t * Math.PI)], 0, 1, 14), angle, x, y);
	return { spine, shape: strip(spine, (t) => width * Math.sin(Math.PI * t ** 0.8) ** 0.9, 22) };
};

export const leaf = (p: Plate, x: number, y: number, length: number, angle: number, width: number, { bend = 0, marked = false, veins = true } = {}) => {
	const { spine, shape } = leafShape(x, y, length, angle, width, bend);
	(marked ? p.markBody : p.body)(shape);
	if (!veins || !p.cut.large) return;
	(marked ? p.markFine : p.fine)(spine.slice(0, -2));
};

export const band = (p: Plate, spine: Line, half: Half, { marked = false, lines = [] as Line[] } = {}) => {
	p.cover(strip(spine, half));
	(marked ? p.markFine : p.fine)(...(lines.length > 0 ? lines : [[]]));
	const count = Math.max(spine.length, 24);
	const side = (sign: number) => beside(spine, typeof half === 'number' ? half * sign : (t) => half(t) * sign, count);
	(marked ? p.mark : p.rim)([side(1), side(-1)]);
};

export const bow = (p: Plate, x: number, y: number, size: number, marked = true) => {
	const ink = marked ? p.markBody : p.body;
	for (const side of [-1, 1]) {
		const tail = poly([x, y], [x + side * size * 0.75, y + size * 0.95], [x + side * size * 0.42, y + size * 0.88], [x + side * size * 0.2, y + size * 1.12]);
		ink(tail);
	}
	for (const side of [-1, 1]) {
		const loop = spline([[x, y], [x + side * size * 0.55, y - size * 0.62], [x + side * size * 1.05, y - size * 0.45], [x + side * size * 1.02, y + size * 0.28], [x + side * size * 0.5, y + size * 0.3]], true);
		ink(loop);
		if (p.cut.large) (marked ? p.markFine : p.fine)([[x + side * size * 0.3, y - size * 0.05], [x + side * size * 0.72, y - size * 0.12]] as Line);
	}
	const knot = oval(x, y, size * 0.24, size * 0.28);
	p.cover(knot, 0);
	(marked ? p.markSolid : p.solid)(knot);
};

export const flag = (p: Plate, x: number, top: number, pole: number, width: number) => {
	p.rim([[x, top], [x, top + pole]] as Line);
	const cloth = close([...sample((t) => [x + width * t, top + width * 0.05 + width * 0.09 * Math.sin(t * turn)], 0, 1, 12), ...sample((t) => [x + width * (1 - t), top + width * 0.62 + width * 0.09 * Math.sin((1 - t) * turn)], 0, 1, 12)]);
	p.markSolid(cloth);
};

export const gear = (x: number, y: number, r: number, teeth: number, depth: number, lean = 0): Line =>
	sample((t) => {
		const wave = Math.max(-1, Math.min(1, 2.6 * Math.cos(teeth * (t - (lean / 360) * turn))));
		const [dx, dy] = polar(r - depth / 2 + (depth / 2) * wave, t);
		return [x + dx, y + dy];
	}, 0, turn, teeth * 18);

export const cog = (p: Plate, x: number, y: number, r: number, teeth: number, lean = 0, marked = false) => {
	const depth = r * 0.24;
	p.body(gear(x, y, r, teeth, depth, lean));
	const hub = r * 0.26;
	if (r - depth - hub > p.cut.gap * 1.6) {
		p.line(oval(x, y, r - depth - p.cut.gap * 0.7));
		const room = (r - depth - p.cut.gap * 0.7 + hub) / 2;
		if (p.cut.large) p.fine(twist(x, y, room, (r - depth - p.cut.gap * 0.7 - hub) / 2 - p.cut.gap * 0.3, teeth, 3));
	}
	(marked ? p.markSolid : p.solid)(oval(x, y, hub));
};

export const slice = (x: number, y: number, inner: number, outer: number, from: number, to: number): Line =>
	close([...arc(x, y, outer, from, to), ...(inner === 0 ? [[x, y] as Point] : arc(x, y, inner, to, from))]);

export const flame = (x: number, y: number, height: number): Line =>
	spline([[x, y], [x + height * 0.3, y - height * 0.28], [x + height * 0.16, y - height * 0.62], [x + height * 0.02, y - height], [x - height * 0.2, y - height * 0.56], [x - height * 0.28, y - height * 0.24]], true);

export const heart = (x: number, y: number, size: number): Line =>
	sample((t) => [x + (size * 16 * Math.sin(t) ** 3) / 17, y - (size * (13 * Math.cos(t) - 5 * Math.cos(2 * t) - 2 * Math.cos(3 * t) - Math.cos(4 * t)) + size * 2) / 17], 0, turn, 72);

export const crescent = (x: number, y: number, r: number, lean = -30): Line =>
	spin(close([...arc(x, y, r, 50, 310), ...arc(x + r * 0.52, y, r * 0.776, 279, 81)]), lean, x, y);

export const burst = (p: Plate, x: number, y: number, r: number, count: number, { marked = false, inner = 0.3 } = {}) => {
	const far = (i: number) => (i % 2 === 0 ? r : r * 0.72);
	(marked ? p.markLine : p.line)(spokes(x, y, r * inner, far, count));
	const dots = spokes(x, y, 0, (i) => far(i) + p.cut.gap * 0.8, count).map(([, tip]) => oval(tip[0], tip[1], p.cut.line * 0.25));
	(marked ? p.markLine : p.line)(dots);
};
