type Point = [x: number, y: number];
type Curve = (t: number) => { at: Point; slope: Point };

const turn = 2 * Math.PI;
const round = (n: number) => Math.round(n * 10) / 10;
const compact = (numbers: number[]) =>
	numbers
		.map((n) => String(round(n)).replace(/^(-?)0\./, '$1.'))
		.reduce((text, n) => (text === '' || n.startsWith('-') ? text + n : `${text} ${n}`), '');

const trace = (curve: Curve, length: number, segments: number, close = false) => {
	const reach = length / segments / 3;
	const start = curve(0);
	let pen: Point = [round(start.at[0]), round(start.at[1])];
	const from = (point: Point, slope: Point, step: number): Point => [point[0] + slope[0] * step - pen[0], point[1] + slope[1] * step - pen[1]];
	let path = `M${compact(pen)}`;
	for (let i = 1; i <= segments; i++) {
		const { at, slope } = curve((i / segments) * length);
		const end: Point = [round(at[0]), round(at[1])];
		const opening = i === 1 ? from(start.at, start.slope, reach) : [];
		const command = i === 1 ? 'c' : 's';
		path += command + compact([...opening, ...from(at, slope, -reach), end[0] - pen[0], end[1] - pen[1]]);
		pen = end;
	}
	return close ? `${path}Z` : path;
};

const polar = (cx: number, cy: number, radius: (angle: number) => number, growth: (angle: number) => number): Curve => (angle) => {
	const [cos, sin, r, dr] = [Math.cos(angle), Math.sin(angle), radius(angle), growth(angle)];
	return { at: [cx + r * cos, cy + r * sin], slope: [dr * cos - r * sin, dr * sin + r * cos] };
};

export const ring = (cx: number, cy: number, radius: number, swing: number, petals: number) =>
	trace(
		polar(cx, cy, (angle) => radius + swing * Math.sin(petals * angle), (angle) => swing * petals * Math.cos(petals * angle)),
		turn,
		petals * 4,
		true,
	);

export const ringTurns = (petals: number, strands: number) =>
	Array.from({ length: strands }, (_, i) => Math.round((i / strands) * (360 / petals) * 1000) / 1000);

export const rosette = (cx: number, cy: number, radius: number, petals: number) =>
	trace(
		polar(cx, cy, (angle) => radius * (0.55 + 0.45 * Math.cos(petals * angle)), (angle) => -radius * 0.45 * petals * Math.sin(petals * angle)),
		turn,
		petals * 8,
		true,
	);

export const lace = (length: number, centre: number, swing: number, period: number) =>
	trace(
		(x) => ({ at: [x, centre + swing * Math.sin((x / period) * turn)], slope: [1, ((swing * turn) / period) * Math.cos((x / period) * turn)] }),
		length,
		Math.ceil((length / period) * 4),
	);

export const laceShifts = (period: number, strands: number) => Array.from({ length: strands }, (_, i) => round((-i / strands) * period));
