import { bounds, lengthOf, oval, sample, spin, within, type Line } from './geometry.ts';
import { polar, turn, type Point } from './path.ts';

const many = (count: number, draw: (i: number) => Line) => Array.from({ length: count }, (_, i) => draw(i));

interface Ruling {
	lean?: number;
	bow?: number;
	from?: number;
	widen?: number;
}

export const ruled = (shape: Line, gap: number, { lean = 0, bow = 0, from = 0.5, widen = 0 }: Ruling = {}): Line[] => {
	const { left, right, top, bottom } = bounds(shape);
	const [x, y, reach] = [(left + right) / 2, (top + bottom) / 2, lean === 0 ? (right - left) / 2 : Math.hypot(right - left, bottom - top) / 2];
	const height = lean === 0 ? (bottom - top) / 2 : reach;
	const lines: Line[] = [];
	let step = gap;
	for (let row = -height - Math.abs(bow) + gap * from; row < height + Math.abs(bow); row += step) {
		const flat = bow === 0 ? [[x - reach - 1, y + row], [x + reach + 1, y + row]] as Line : sample((u) => [x + u * reach, y + row + bow * (1 - u * u)], -1, 1, 16);
		lines.push(lean === 0 ? flat : spin(flat, lean, x, y));
		step += widen;
	}
	return within(shape, lines);
};

export const shadow = (shape: Line, depth: number, gap: number, lean = -45) => {
	const lit = shape.map(([x, y]): Point => [x - depth, y - depth]);
	return { lines: ruled(shape, gap, { lean }), lit };
};

export interface Lathework {
	inner: number;
	outer: number;
	lobes: number;
	waves?: number;
	step?: number;
	swell?: number;
}

const divisor = (a: number, b: number): number => (b === 0 ? a : divisor(b, a % b));

export const lathework = (x: number, y: number, { inner, outer, lobes, waves = 1, step = 1, swell = 0 }: Lathework): Line[] => {
	const swings = lobes * waves + step;
	const cut = sample((angle) => {
		const high = outer - (swell * (1 - Math.cos(lobes * angle))) / 2;
		const [px, py] = polar((inner + high) / 2 + ((high - inner) / 2) * Math.sin(swings * angle), angle);
		return [x + px, y + py];
	}, 0, turn, swings * 18);
	return many(lobes / divisor(step, lobes), (i) => spin(cut, (i * 360) / lobes, x, y));
};

export const twist = (x: number, y: number, radius: number, swing: number, waves: number, strands: number): Line[] =>
	many(strands, (i) => sample((angle) => {
		const [px, py] = polar(radius + swing * Math.sin(waves * angle + (i / strands) * turn), angle);
		return [x + px, y + py];
	}, 0, turn, waves * 16));

export const rose = (x: number, y: number, radius: number, petals: number, inner = 0.15, lean = -90): Line =>
	spin(sample((angle) => {
		const [px, py] = polar(radius * ((1 + inner) / 2 + ((1 - inner) / 2) * Math.cos(petals * angle)), angle);
		return [x + px, y + py];
	}, 0, turn, petals * 20), lean, x, y);

export const rings = (x: number, y: number, from: number, to: number, gap: number): Line[] =>
	many(Math.floor((to - from) / gap + 1.001), (i) => oval(x, y, from + i * gap));

export const spokes = (x: number, y: number, inner: number, outer: number | ((i: number) => number), count: number, lean = -90, sweep = 360): Line[] =>
	many(count, (i) => {
		const angle = ((lean + (i * sweep) / count) / 360) * turn;
		const [near, far] = [polar(inner, angle), polar(typeof outer === 'number' ? outer : outer(i), angle)];
		return [[x + near[0], y + near[1]], [x + far[0], y + far[1]]];
	});

export const evenly = (line: Line, count: number): { point: Point; along: Point }[] => {
	const total = lengthOf(line);
	const found: { point: Point; along: Point }[] = [];
	let [i, passed] = [1, 0];
	for (let n = 0; n < count; n++) {
		const target = (total * n) / (count - 1);
		let length = Math.hypot(line[i][0] - line[i - 1][0], line[i][1] - line[i - 1][1]);
		while (i < line.length - 1 && passed + length < target) {
			passed += length;
			i++;
			length = Math.hypot(line[i][0] - line[i - 1][0], line[i][1] - line[i - 1][1]);
		}
		const t = length === 0 ? 0 : Math.min(1, (target - passed) / length);
		const [[ax, ay], [bx, by]] = [line[i - 1], line[i]];
		found.push({ point: [ax + (bx - ax) * t, ay + (by - ay) * t], along: [(bx - ax) / (length || 1), (by - ay) / (length || 1)] });
	}
	return found;
};

export const weave = (spine: Line, half: number | ((t: number) => number), waves: number, strands: number): Line[] => {
	const count = Math.ceil(waves * 16) + 1;
	const stops = evenly(spine, count);
	return many(strands, (i) => stops.map(({ point: [x, y], along: [dx, dy] }, n): Point => {
		const t = n / (count - 1);
		const off = (typeof half === 'number' ? half : half(t)) * Math.sin((waves * t + i / strands) * turn);
		return [x - dy * off, y + dx * off];
	}));
};

export const beside = (spine: Line, off: number | ((t: number) => number), count = spine.length): Line =>
	evenly(spine, count).map(({ point: [x, y], along: [dx, dy] }, n): Point => {
		const by = typeof off === 'number' ? off : off(n / (count - 1));
		return [x - dy * by, y + dx * by];
	});

export const strip = (spine: Line, half: number | ((t: number) => number), count = Math.max(12, spine.length)): Line => {
	const side = (sign: number) => beside(spine, typeof half === 'number' ? half * sign : (t) => half(t) * sign, count);
	const shape = [...side(1), ...side(-1).toReversed()];
	return [...shape, shape[0]];
};
