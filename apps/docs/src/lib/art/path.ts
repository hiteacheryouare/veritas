export type Point = [x: number, y: number];
export type Curve = (t: number) => Point;

export const turn = 2 * Math.PI;

export const tenth = (n: number) => Math.round(n * 10) / 10;

export const compact = (numbers: number[]) =>
	numbers
		.map((n) => String(tenth(n)).replace(/^(-?)0\./, '$1.'))
		.reduce((text, n) => (text === '' || n.startsWith('-') ? text + n : `${text} ${n}`), '');

export const polar = (radius: number, angle: number): Point => [radius * Math.cos(angle), radius * Math.sin(angle)];

export const segment = (from: Point, to: Point) => `M${compact(from)}L${compact(to)}`;

export const trace = (curve: Curve, from: number, to: number, segments: number, close = false) => {
	const step = (to - from) / segments;
	const nudge = step / 500;
	const handle = (t: number): Point => {
		const [before, after] = [curve(t - nudge), curve(t + nudge)];
		return [((after[0] - before[0]) / (2 * nudge)) * (step / 3), ((after[1] - before[1]) / (2 * nudge)) * (step / 3)];
	};
	const start = curve(from);
	let pen: Point = [tenth(start[0]), tenth(start[1])];
	let path = `M${compact(pen)}`;
	for (let i = 1; i <= segments; i++) {
		const t = from + step * i;
		const [at, lean] = [curve(t), handle(t)];
		const end: Point = [tenth(at[0]), tenth(at[1])];
		const opening = i === 1 ? handle(from) : [];
		path += (i === 1 ? 'c' : 's') + compact([...opening, at[0] - lean[0] - pen[0], at[1] - lean[1] - pen[1], end[0] - pen[0], end[1] - pen[1]]);
		pen = end;
	}
	return close ? `${path}Z` : path;
};
