import { close, grow, holds, lengthOf, outside, simplify, within, type Line } from './geometry.ts';
import { ruled, shadow } from './patterns.ts';

export type Size = 'small' | 'large';
export type Weight = 'rim' | 'line' | 'fine';

export interface Cut extends Record<Weight, number> {
	large: boolean;
	gap: number;
	halo: number;
}

interface Stroke {
	lines: Line[];
	weight: Weight;
	marked: boolean;
}

interface Solid {
	shape: Line;
	marked: boolean;
	after: number;
}

const gather = (lines: Line | Line[]) => (Array.isArray(lines[0]?.[0]) ? (lines as Line[]) : [lines as Line]);

interface Press {
	strokes: Stroke[];
	solids: Solid[];
	lay: (lines: Line[], weight: Weight, marked: boolean) => void;
	fill: (shape: Line, marked: boolean) => void;
	erase: (shape: Line) => void;
}

const tools = (cut: Cut, press: Press) => {
	const { lay, fill, erase } = press;
	const pen = (weight: Weight, marked = false) => (...lines: (Line | Line[])[]) => lay(lines.flatMap(gather), weight, marked);
	const fine = pen('fine');
	const cover = (shape: Line, halo = cut.halo) => erase(halo === 0 ? shape : grow(shape, halo));
	const body = (marked: boolean) => (shape: Line, lines: Line[] = []) => {
		cover(shape);
		if (lines.length > 0) lay(lines, 'fine', marked);
		lay([shape], 'rim', marked);
	};
	return {
		cut,
		press,
		cover,
		rim: pen('rim'),
		line: pen('line'),
		fine,
		mark: pen('rim', true),
		markLine: pen('line', true),
		markFine: pen('fine', true),
		solid: (...shapes: Line[]) => shapes.forEach((shape) => fill(shape, false)),
		markSolid: (...shapes: Line[]) => shapes.forEach((shape) => fill(shape, true)),
		body: body(false),
		markBody: body(true),
		fence: (shape: Line, by = cut.gap): Line => {
			if (!cut.large) return shape;
			const inner = grow(shape, -by);
			fine(inner);
			return inner;
		},
		tone: (shape: Line, lean = 0, gap = cut.gap) => fine(ruled(shape, gap, { lean })),
		shade: (shape: Line, depth: number, lean = -45, gap = cut.gap) => {
			const { lines, lit } = shadow(shape, depth, gap, lean);
			fine(outside(lit, lines));
		},
	};
};

export type Plate = ReturnType<typeof tools>;

export const plate = (cut: Cut): Plate => {
	const strokes: Stroke[] = [];
	const solids: Solid[] = [];
	return tools(cut, {
		strokes,
		solids,
		lay: (lines, weight, marked) => { strokes.push({ lines, weight, marked }); },
		fill: (shape, marked) => { solids.push({ shape, marked, after: strokes.length }); },
		erase: (shape) => {
			for (const stroke of strokes) stroke.lines = outside(shape, stroke.lines);
			for (let i = solids.length - 1; i >= 0; i--) {
				const { shape: solid } = solids[i];
				const [hidden, shown] = [within(shape, [solid]), outside(shape, [solid])];
				if ((hidden.length > 0 && shown.length > 0) || (hidden.length === 0 && holds(solid, shape[0]))) throw new Error('A shape can only cover a solid completely');
				if (hidden.length > 0) solids.splice(i, 1);
			}
		},
	});
};

export const placed = ({ cut, press }: Plate, x: number, y: number, by: number, plain = false): Plate => {
	const move = (line: Line): Line => line.map(([px, py]) => [x + px * by, y + py * by]);
	const weights = { rim: cut.rim / by, line: cut.line / by, fine: cut.fine / by, gap: cut.gap / by, halo: cut.halo / by };
	return tools({ large: cut.large, ...weights }, {
		...press,
		lay: (lines, weight, marked) => press.lay(lines.map(move), weight, marked && !plain),
		fill: (shape, marked) => press.fill(move(shape), marked && !plain),
		erase: (shape) => press.erase(move(shape)),
	});
};

const round = (n: number, grain: number) => String(Math.round(n * grain) / grain).replace(/^(-?)0\./, '$1.');

const write = (line: Line, grain: number) => {
	const closed = line.length > 2 && Math.hypot(line[0][0] - line.at(-1)![0], line[0][1] - line.at(-1)![1]) < 1e-6;
	const points = simplify(line, 0.55 / grain).map(([x, y]) => [Math.round(x * grain), Math.round(y * grain)]);
	const steps = points.slice(1, closed ? -1 : undefined).map(([x, y], i) => [x - points[i][0], y - points[i][1]]);
	const join = (numbers: number[]) => numbers.map((n) => round(n / grain, grain)).reduce((text, n) => (text === '' || n.startsWith('-') ? text + n : `${text} ${n}`), '');
	return `M${join(points[0])}l${join(steps.flat())}${closed ? 'z' : ''}`;
};

export interface Inks {
	ink: string;
	mark: string;
}

export const inherited: Inks = { ink: 'currentColor', mark: 'var(--mark, currentColor)' };

export const print = ({ cut, press: { strokes, solids } }: Plate, { ink, mark }: Inks = inherited, grain = 20) => {
	const parts = strokes.map(({ lines, weight, marked }, i) => ({
		order: i,
		attrs: (() => {
			const long = lines.filter((line) => lengthOf(line) > cut.fine * 0.8);
			if (long.length === 0) return '';
			const lengths = long.map(lengthOf);
			const total = lengths.reduce((sum, length) => sum + length, 0) / Math.max(...lengths);
			return `d="${long.map((line) => write(line, grain)).join('')}" stroke-width="${cut[weight]}"${marked ? ` stroke="${mark}"` : ''} pathLength="${Math.ceil(total * 1000) / 1000}"`;
		})(),
	}));
	const fills = solids.map(({ shape, marked, after }) => ({
		order: after - 0.5,
		attrs: `d="${write(close(shape), grain)}" fill="${marked ? mark : ink}" stroke="none" pathLength="1"`,
	}));
	const layers = [...parts, ...fills].filter(({ attrs }) => attrs !== '').toSorted((a, b) => a.order - b.order);
	const drawn = layers.map(({ attrs }, i) => `<path class="ink" style="--at:${Math.round((i / Math.max(1, layers.length - 1)) * 100) / 100}" ${attrs}/>`).join('');
	return `<g fill="none" stroke="${ink}" stroke-linecap="round" stroke-linejoin="round">${drawn}</g>`;
};
