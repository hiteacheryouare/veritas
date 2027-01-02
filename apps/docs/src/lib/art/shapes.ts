import { compact, polar, segment, tenth, trace, turn, type Curve, type Point } from './path.ts';

let prefix = 'art';
let drawn = 0;
const nextId = () => `${prefix}-${(drawn++).toString(36)}`;

export const engrave = (name: string, draw: () => string) => {
	prefix = name;
	drawn = 0;
	return draw();
};

const motto = 'OWN YOUR FINANCES';

const thousandth = (n: number) => Math.round(n * 1000) / 1000;
const divisor = (a: number, b: number): number => (b === 0 ? a : divisor(b, a % b));

export const each = (count: number, draw: (i: number) => string) => Array.from({ length: count }, (_, i) => draw(i));
export const times = (count: number, draw: (i: number) => string) => each(count, draw).join('');

export const group = (attrs: string, body: string) => `<g ${attrs}>${body}</g>`;
export const lines = (body: string, attrs = '') => group(`fill="none" stroke="currentColor" ${attrs}`, body);
export const at = (x: number, y: number, body: string) => group(`transform="translate(${tenth(x)} ${tenth(y)})"`, body);

export const layers = (parts: string[]) =>
	parts.map((part, i) => group(`class="ink" style="--at:${Math.round((i / Math.max(1, parts.length - 1)) * 100) / 100}"`, part)).join('');

export const still = (markup: string) =>
	markup.replace(/<g class="ink"[^>]*>/g, '<g>').replace(/ class="dotted"| pathLength="[^"]*"/g, '');

const penned = (attrs: string, length = 1) => (attrs.includes('stroke-dasharray') ? `class="dotted" ${attrs}` : `pathLength="${length}" ${attrs}`);

export const path = (d: string, attrs = '') => `<path d="${d}" ${penned(attrs)}/>`;
export const rect = (width: number, height: number, attrs = '') => `<rect width="${tenth(width)}" height="${tenth(height)}" ${penned(attrs)}/>`;

export const strokes = (segments: [from: Point, to: Point][], attrs = '') => {
	const lengths = segments.map(([from, to]) => Math.hypot(to[0] - from[0], to[1] - from[1]));
	const inLongest = lengths.reduce((sum, length) => sum + length, 0) / Math.max(...lengths);
	return `<path d="${segments.map(([from, to]) => segment(from, to)).join('')}" ${penned(attrs, thousandth(inLongest))}/>`;
};

export const circle = (r: number, attrs = '', x = 0, y = 0) => `<circle ${x ? `cx="${tenth(x)}" ` : ''}${y ? `cy="${tenth(y)}" ` : ''}r="${tenth(r)}" ${penned(attrs)}/>`;

export const clip = (shape: string, body: string) => {
	const id = nextId();
	return `<clipPath id="${id}">${shape}</clipPath><g clip-path="url(#${id})">${body}</g>`;
};

const turned = (d: string, angles: number[], attrs: string) => {
	const id = nextId();
	return group(attrs, `<path id="${id}" d="${d}" pathLength="1"/>${angles.map((angle) => `<use href="#${id}" transform="rotate(${thousandth(angle)})"/>`).join('')}`);
};

export interface Lathe {
	inner: number;
	outer: number;
	lobes: number;
	waves: number;
	step: number;
	innerSwell?: number;
	outerSwell?: number;
	attrs?: string;
}

export const lathe = ({ inner, outer, lobes, waves, step, innerSwell = 0, outerSwell = 0, attrs = '' }: Lathe) => {
	const swings = lobes * waves + step;
	const cut: Curve = (angle) => {
		const swell = Math.cos(lobes * angle);
		const low = inner + (innerSwell * (1 + swell)) / 2;
		const high = outer - (outerSwell * (1 - swell)) / 2;
		return polar((low + high) / 2 + ((high - low) / 2) * Math.sin(swings * angle), angle);
	};
	const cuts = lobes / divisor(step, lobes);
	return turned(trace(cut, 0, turn, swings * 4, true), Array.from({ length: cuts - 1 }, (_, i) => ((i + 1) * 360) / lobes), attrs);
};

export const guilloche = (radius: number, swing: number, waves: number, strands: number, attrs = '') =>
	turned(
		trace((angle) => polar(radius + swing * Math.sin(waves * angle), angle), 0, turn, waves * 4, true),
		Array.from({ length: strands - 1 }, (_, i) => ((i + 1) / strands) * (360 / waves)),
		attrs,
	);

export const rosette = (radius: number, petals: number, inner: number, attrs = '') =>
	path(trace((angle) => polar(radius * ((1 + inner) / 2 + ((1 - inner) / 2) * Math.cos(petals * angle)), angle), 0, turn, petals * 8, true), attrs);

export const ticks = (radius: number, length: number, count: number, width: number, attrs = '') =>
	circle(radius, `fill="none" stroke-width="${length}" stroke-dasharray="${width} ${thousandth((turn * radius) / count - width)}" ${attrs}`);

export const microprint = (radius: number, size: number) => {
	const id = nextId();
	const around = Math.round(turn * radius);
	const repeats = Math.round(around / (motto.length * size * 0.68));
	const words = `${motto} `.replaceAll(' ', '\u00a0');
	const text = times(repeats, (i) => `<tspan class="word" style="--along:${Math.round((i / repeats) * 100) / 100}">${words}</tspan>`);
	return `<path id="${id}" d="M0 ${-radius}A${radius} ${radius} 0 1 1 0 ${radius}A${radius} ${radius} 0 1 1 0 ${-radius}" stroke="none"/><text font-size="${size}" font-weight="700" fill="currentColor" stroke="none" textLength="${around}"><textPath href="#${id}" textLength="${around}">${text}</textPath></text>`;
};

export interface Ribbon {
	top: number;
	bottom: number;
	length: number;
	waves: number;
	strands: number;
	swell?: number;
	attrs?: string;
}

const strand = ({ top, bottom, length, waves, strands, swell = 0 }: Ribbon, width: number) => {
	const period = length / (waves + 1 / strands);
	const cut: Curve = (x) => {
		const pinch = (swell * (1 + Math.cos((x / length) * turn))) / 2;
		const [low, high] = [top + pinch, bottom - pinch];
		return [x, (low + high) / 2 + ((high - low) / 2) * Math.sin((x / period) * turn)];
	};
	return trace(cut, 0, width, Math.ceil((width / period) * 4));
};

const slid = (ribbon: Ribbon, width: number) => {
	const id = nextId();
	return times(ribbon.strands, (i) => (i === 0 ? `<path id="${id}" d="${strand(ribbon, width)}" pathLength="1"/>` : `<use href="#${id}" x="${-i * ribbon.length}"/>`));
};

export const ribbon = (shape: Ribbon & { width: number }) => group(shape.attrs ?? '', slid(shape, shape.width + shape.strands * shape.length));

export const ribbonPattern = (shape: Ribbon, height: number, vertical = false) => {
	const id = nextId();
	return `<defs><pattern id="${id}" x="${vertical ? 0 : '50%'}" width="${shape.length}" height="${height}" patternUnits="userSpaceOnUse"${vertical ? ` patternTransform="rotate(90) translate(0 ${-height})"` : ''}>${lines(slid(shape, shape.strands * shape.length))}</pattern></defs><rect width="100%" height="100%" fill="url(#${id})"/>`;
};

export const sector = (inner: number, outer: number, from: number, to: number) => {
	const wide = to - from > Math.PI ? 1 : 0;
	const back = inner === 0 ? 'L0 0' : `L${compact(polar(inner, to))}A${inner} ${inner} 0 ${wide} 0 ${compact(polar(inner, from))}`;
	return `M${compact(polar(outer, from))}A${outer} ${outer} 0 ${wide} 1 ${compact(polar(outer, to))}${back}Z`;
};
