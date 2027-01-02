import { polar, turn, type Curve, type Point } from './path.ts';

export type Line = Point[];

export const sample = (curve: Curve, from: number, to: number, steps: number): Line =>
	Array.from({ length: steps + 1 }, (_, i) => curve(from + ((to - from) * i) / steps));

export const shift = (line: Line, x: number, y: number): Line => line.map(([px, py]) => [px + x, py + y]);

export const spin = (line: Line, degrees: number, x = 0, y = 0): Line => {
	const [cos, sin] = [Math.cos((degrees / 360) * turn), Math.sin((degrees / 360) * turn)];
	return line.map(([px, py]) => [x + (px - x) * cos - (py - y) * sin, y + (px - x) * sin + (py - y) * cos]);
};

export const resize = (line: Line, by: number, x = 0, y = 0): Line => line.map(([px, py]) => [x + (px - x) * by, y + (py - y) * by]);

export const flip = (line: Line, x: number): Line => line.map(([px, py]) => [2 * x - px, py]);

export const stroke = (...points: Point[]): Line => points;

export const close = (line: Line): Line => [...line, line[0]];

export const spline = (points: Line, closed = false, steps = 10): Line => {
	const last = points.length - 1;
	const pick = (i: number) => (closed ? points[(i + points.length) % points.length] : points[Math.min(last, Math.max(0, i))]);
	const spans = closed ? points.length : last;
	const line = Array.from({ length: spans }, (_, i) => {
		const [a, b, c, d] = [pick(i - 1), pick(i), pick(i + 1), pick(i + 2)];
		return Array.from({ length: steps }, (__, s): Point => {
			const t = s / steps;
			const blend = (n: 0 | 1) =>
				0.5 * (2 * b[n] + (c[n] - a[n]) * t + (2 * a[n] - 5 * b[n] + 4 * c[n] - d[n]) * t ** 2 + (3 * b[n] - a[n] - 3 * c[n] + d[n]) * t ** 3);
			return [blend(0), blend(1)];
		});
	}).flat();
	return [...line, closed ? line[0] : points[last]];
};

export const turned = (x: number, profile: Line, smooth = true): Line => {
	const right = (smooth ? spline(profile) : profile).map(([half, y]): Point => [x + half, y]);
	return close([...right, ...flip(right, x).toReversed()]);
};

export const oval = (x: number, y: number, rx: number, ry = rx): Line =>
	sample((t) => [x + rx * Math.cos(t), y + ry * Math.sin(t)], -turn / 4, (3 * turn) / 4, Math.max(28, Math.ceil(Math.max(rx, ry) * 1.6)));

export const arc = (x: number, y: number, radius: number, from: number, to: number, ry = radius): Line =>
	sample(
		(degrees) => [x + radius * Math.cos((degrees / 360) * turn), y + ry * Math.sin((degrees / 360) * turn)],
		from,
		to,
		Math.max(6, Math.ceil((radius * Math.abs(to - from)) / 70)),
	);

export const poly = (...points: Point[]): Line => close(points);

export const box = (x: number, y: number, width: number, height: number, radius = 0): Line => {
	if (radius === 0) return poly([x, y], [x + width, y], [x + width, y + height], [x, y + height]);
	const corner = (cx: number, cy: number, from: number) => arc(cx, cy, radius, from, from + 90);
	return close([
		...corner(x + radius, y + radius, 180),
		...corner(x + width - radius, y + radius, 270),
		...corner(x + width - radius, y + height - radius, 0),
		...corner(x + radius, y + height - radius, 90),
	]);
};

export const star = (x: number, y: number, outer: number, inner: number, points: number, lean = -90): Line =>
	close(Array.from({ length: points * 2 }, (_, i): Point => {
		const [dx, dy] = polar(i % 2 === 0 ? outer : inner, ((lean + (i * 180) / points) / 360) * turn);
		return [x + dx, y + dy];
	}));

export const bounds = (line: Line) => {
	const [xs, ys] = [line.map(([x]) => x), line.map(([, y]) => y)];
	return { left: Math.min(...xs), right: Math.max(...xs), top: Math.min(...ys), bottom: Math.max(...ys) };
};

export const holds = (shape: Line, [x, y]: Point) => {
	let winding = 0;
	for (let i = 1; i < shape.length; i++) {
		const [[ax, ay], [bx, by]] = [shape[i - 1], shape[i]];
		if (ay <= y === by <= y) continue;
		const side = (bx - ax) * (y - ay) - (x - ax) * (by - ay);
		if (ay <= y && side > 0) winding++;
		if (ay > y && side < 0) winding--;
	}
	return winding !== 0;
};

const crossings = (shape: Line, [ax, ay]: Point, [bx, by]: Point) => {
	const [dx, dy] = [bx - ax, by - ay];
	const found: number[] = [];
	for (let i = 1; i < shape.length; i++) {
		const [[cx, cy], [ex, ey]] = [shape[i - 1], shape[i]];
		const [sx, sy] = [ex - cx, ey - cy];
		const across = dx * sy - dy * sx;
		if (Math.abs(across) < 1e-9) continue;
		const t = ((cx - ax) * sy - (cy - ay) * sx) / across;
		const u = ((cx - ax) * dy - (cy - ay) * dx) / across;
		if (t > 1e-6 && t < 1 - 1e-6 && u >= 0 && u <= 1) found.push(t);
	}
	return found.toSorted((a, b) => a - b);
};

const same = ([ax, ay]: Point, [bx, by]: Point) => Math.abs(ax - bx) < 1e-6 && Math.abs(ay - by) < 1e-6;

export const split = (line: Line, shape: Line) => {
	const edge = bounds(shape);
	const pieces: { within: boolean; line: Line }[] = [];
	const lay = (from: Point, to: Point, within: boolean) => {
		const open = pieces.at(-1);
		if (open && open.within === within) open.line.push(to);
		else pieces.push({ within, line: [from, to] });
	};
	for (let i = 1; i < line.length; i++) {
		const [from, to] = [line[i - 1], line[i]];
		const clear = Math.max(from[0], to[0]) < edge.left || Math.min(from[0], to[0]) > edge.right || Math.max(from[1], to[1]) < edge.top || Math.min(from[1], to[1]) > edge.bottom;
		if (clear) {
			lay(from, to, false);
			continue;
		}
		const along = (t: number): Point => [from[0] + (to[0] - from[0]) * t, from[1] + (to[1] - from[1]) * t];
		const stops = [0, ...crossings(shape, from, to), 1];
		for (let s = 1; s < stops.length; s++) lay(along(stops[s - 1]), along(stops[s]), holds(shape, along((stops[s - 1] + stops[s]) / 2)));
	}
	const [first, last] = [pieces[0], pieces.at(-1)];
	if (pieces.length > 1 && first.within === last!.within && same(line[0], line.at(-1)!)) {
		first.line = [...last!.line, ...first.line.slice(1)];
		pieces.pop();
	}
	return pieces;
};

export const within = (shape: Line, lines: Line[]) => lines.flatMap((line) => split(line, shape).filter((piece) => piece.within).map((piece) => piece.line));
export const outside = (shape: Line, lines: Line[]) => lines.flatMap((line) => split(line, shape).filter((piece) => !piece.within).map((piece) => piece.line));

const area = (shape: Line) => shape.slice(1).reduce((sum, [x, y], i) => sum + shape[i][0] * y - x * shape[i][1], 0) / 2;

const normal = (a: Point, b: Point): Point => {
	const length = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
	return [(b[1] - a[1]) / length, (a[0] - b[0]) / length];
};

export const grow = (shape: Line, by: number): Line => {
	const ring = shape.slice(1).filter((point, i) => !same(point, shape[i]));
	const sign = Math.sign(area(shape)) * by;
	return close(ring.map((point, i) => {
		const [before, after] = [ring.at(i - 1)!, ring[(i + 1) % ring.length]];
		const [[ax, ay], [bx, dy]] = [normal(before, point), normal(point, after)];
		const spread = Math.max(0.4, 1 + ax * bx + ay * dy);
		return [point[0] + ((ax + bx) * sign) / spread, point[1] + ((ay + dy) * sign) / spread];
	}));
};

export const lengthOf = (line: Line) => line.slice(1).reduce((sum, [x, y], i) => sum + Math.hypot(x - line[i][0], y - line[i][1]), 0);

const drift = ([x, y]: Point, [ax, ay]: Point, [bx, by]: Point) => {
	const [dx, dy] = [bx - ax, by - ay];
	const t = Math.min(1, Math.max(0, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy || 1)));
	return Math.hypot(x - ax - t * dx, y - ay - t * dy);
};

export const simplify = (line: Line, tolerance: number): Line => {
	if (line.length < 3) return line;
	let [worst, at] = [0, 0];
	for (let i = 1; i < line.length - 1; i++) {
		const off = drift(line[i], line[0], line.at(-1)!);
		if (off > worst) [worst, at] = [off, i];
	}
	if (worst <= tolerance) return [line[0], line.at(-1)!];
	return [...simplify(line.slice(0, at + 1), tolerance), ...simplify(line.slice(at), tolerance).slice(1)];
};
