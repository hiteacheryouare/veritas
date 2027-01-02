import { compact, polar, segment, tenth, trace, turn, type Curve, type Point } from './path.ts';
import { at, circle, clip, each, engrave, group, guilloche, lathe, layers, lines, path, rect, ribbon, rosette, sector, strokes, ticks, times } from './shapes.ts';

export type Tone = 'indigo' | 'deep' | 'blue' | 'paper';

interface Cover {
	tone: Tone;
	draw: () => string;
}

export const coverWidth = 640;
export const coverHeight = 400;

const mark = 'stroke="var(--mark)"';
const markFill = 'fill="var(--mark)" stroke="none"';
const groundFill = 'fill="var(--ground)"';
const middle = { x: coverWidth / 2, y: coverHeight / 2 };

const across = (curve: Curve, segments: number) => trace(curve, 0, coverWidth, segments);

interface Rows {
	from: number;
	to: number;
	gap: number;
	bend?: (x: number, y: number) => number;
	attrs?: string;
	segments?: number;
}

const rows = ({ from, to, gap, bend = (_, y) => y, attrs = '', segments = 1 }: Rows) =>
	group(attrs, times(Math.floor((to - from) / gap) + 1, (i) => path(across((x) => [x, bend(x, from + i * gap)], segments))));

const everySliceFilled = () => {
	const radius = 158;
	const cuts = [0, 0.28, 0.43, 0.52, 0.7, 0.79, 1];
	const gaps = [7, 12, 5, 9, 16, 6];
	const angles = [20, 95, 150, -35, 60, 0];
	const slices = each(gaps.length, (i) => {
		const slice = sector(0, radius, cuts[i] * turn - turn / 4, cuts[i + 1] * turn - turn / 4);
		const hatch = Array.from({ length: Math.ceil((radius * 3) / gaps[i]) }, (_, row): [Point, Point] => [[-260, row * gaps[i] - radius * 1.5], [260, row * gaps[i] - radius * 1.5]]);
		return clip(path(slice), strokes(hatch, `transform="rotate(${angles[i]}) translate(0 3)" ${i === 4 ? `${mark} stroke-width="3"` : ''}`)) + path(slice, 'stroke-width="3"');
	});
	return at(middle.x, middle.y, layers([circle(radius + 14, 'stroke-width="1.2"'), ticks(radius + 22, 9, 120, 2), ...slices]));
};

const unevenSwells = () => {
	const swells = [[118, 26, 70], [348, 38, 172], [556, 20, 104]];
	const height = (x: number) => swells.reduce((sum, [centre, width, tall]) => sum + tall * Math.exp(-(((x - centre) / width) ** 2) / 1.1), 5);
	const strands = each(15, (i) =>
		path(trace((x) => [x, middle.y + height(x) * Math.sin(((x / 92) + i / 15) * turn)], -10, 650, 110), i === 0 ? `${mark} stroke-width="2.2"` : ''));
	return layers([rows({ from: 20, to: 390, gap: 18, attrs: 'opacity=".28"' }), ...strands]);
};

const wallsAroundACore = () => {
	const walls = [[372, 72], [318, 60], [262, 52], [204, 40], [144, 30]];
	const arches = each(walls.length, (i) => {
		const [radius, waves] = walls[i];
		return circle(radius, `${groundFill} stroke-width="3.5"`) + guilloche(radius - 22, 15, waves, 5 + i);
	});
	return at(middle.x, coverHeight, layers([...arches, circle(96, 'stroke-width="3.5"') + circle(82, markFill)]));
};

const seasonalSwing = (x: number) => 10 + 34 * Math.sin((x / 640) * Math.PI * 1.5 + 0.5) ** 2 + 8 * Math.sin(x / 90);

const seasonalPhase = (x: number) => (x / 640) * 3.6 * turn + 1.5 * Math.sin((x / 640) * turn * 1.1);

const looseAndTight = () =>
	layers(each(29, (i) => {
		const row = i - 3;
		const cut = across((x) => [x, row * 17 + seasonalSwing(x) * Math.sin(seasonalPhase(x))], 40);
		return path(cut, row === 11 ? `${mark} stroke-width="6"` : `stroke-width="${row % 2 === 0 ? 4 : 2}"`);
	}));

const sharedFlower = () => lathe({ inner: 34, outer: 164, lobes: 16, waves: 1, step: 2, outerSwell: 20, attrs: 'stroke-width="1.5"' });

const twoThatOverlap = () => {
	const [left, right] = [232, 408];
	const edged = (x: number) => at(x, middle.y, circle(170, 'stroke-width="3"') + sharedFlower());
	const shared = `${rect(coverWidth, coverHeight, markFill)}${group('stroke="var(--overlap)" stroke-width="1"', at(left, middle.y, sharedFlower()) + at(right, middle.y, sharedFlower()))}`;
	return layers([edged(left), edged(right), clip(circle(168, '', left, middle.y), clip(circle(168, '', right, middle.y), shared))]);
};

const netReach = (x: number) => 9 + 205 * Math.abs((x - middle.x) / middle.x) ** 1.7;

const netPulledThin = () => {
	const lengthwise = each(31, (i) =>
		path(across((x) => [x, middle.y + (i / 15 - 1) * netReach(x)], 20), i === 15 ? `${mark} stroke-width="3"` : ''));
	const crosswise = each(41, (i) => {
		const t = i / 20 - 1;
		const x = middle.x + middle.x * Math.sign(t) * Math.abs(t) ** 0.62;
		return path(`M${compact([x, middle.y - netReach(x)])}Q${compact([middle.x + (x - middle.x) * 0.9, middle.y, x, middle.y + netReach(x)])}`);
	});
	return layers([...lengthwise, ...crosswise]);
};

const shorterStrips = () => {
	const strips = [
		{ width: 600, length: 120, waves: 1, strands: 7 },
		{ width: 520, length: 96, waves: 2, strands: 5 },
		{ width: 486, length: 150, waves: 1, strands: 9 },
		{ width: 402, length: 80, waves: 1, strands: 6 },
		{ width: 338, length: 110, waves: 3, strands: 4 },
		{ width: 300, length: 66, waves: 1, strands: 7 },
	];
	return layers(each(strips.length, (i) => {
		const { width, ...cut } = strips[i];
		const y = 26 + i * 61;
		const last = i === strips.length - 1;
		return (
			clip(rect(width, 54, `y="${y - 3}"`), ribbon({ ...cut, width: 660, top: y + 2, bottom: y + 46, attrs: last ? `${mark} stroke-width="1.8"` : '' })) +
			path(`M0 ${y - 3}H${width}V${y + 51}H0`, `stroke-width="2.6" ${last ? mark : ''}`)
		);
	}));
};

const squaresTurningIn = () =>
	at(middle.x, middle.y, layers(each(42, (i) => {
		const side = 860 * 0.926 ** i;
		return rect(side, side, `x="${tenth(-side / 2)}" y="${tenth(-side / 2)}" transform="rotate(${(i * 4.6).toFixed(1)})" stroke-width="${i % 4 ? 1.1 : 2.6}" ${i === 40 ? markFill : ''}`);
	})));

const drawerOfSeals = () =>
	layers(each(28, (i) => {
		const [column, row] = [i % 7, Math.floor(i / 7)];
		const kind = (column * 3 + row * 5) % 7;
		const kept = kind < 3;
		const found = column === 3 && row === 1;
		const inside = kept
			? rosette(42, [8, 12, 6][kind], 0.15, 'stroke-width="1.5"') + circle(9, 'fill="currentColor" stroke="none"')
			: kind < 5 ? circle(38, 'opacity=".45"') + circle(30, 'opacity=".45"') : '';
		const seal = found ? circle(46, markFill) + group('color="var(--overlap)" stroke="currentColor"', inside) : inside;
		return at(column * 100 + 20, row * 100 + 50, seal + circle(46, kept ? 'stroke-width="3"' : 'stroke-width="1" opacity=".45"'));
	}));

const wideningSpiral = () =>
	at(270, 215, layers(each(14, (i) =>
		path(
			trace((t) => {
				const radius = 7 * Math.exp(t * 0.152);
				const angle = t + (i / 14) * turn * 0.52;
				return [radius * Math.cos(angle) * 1.15, radius * Math.sin(angle)];
			}, 0, 26.5, 150),
			i === 0 ? `${mark} stroke-width="3.4"` : 'stroke-width="1.2"',
		))));

const route = (side: number, period: number, attrs: string) =>
	times(11, (i) => path(across((x) => {
		const bow = Math.sin((Math.PI * x) / coverWidth);
		return [x, middle.y + side * bow * 118 + (7 + 34 * bow) * Math.sin((x / period + i / 11) * turn)];
	}, Math.ceil((coverWidth / period) * 4.5)), attrs));

const twoRoutes = () => {
	return layers([rows({ from: 8, to: 396, gap: 16, attrs: 'opacity=".22"' }), route(-1, 92, ''), route(1, 213, mark)]);
};

const broughtUpClose = () => {
	const glass = { x: 376, y: 200, radius: 150 };
	const bend = (x: number, y: number) => {
		const half = Math.sqrt(Math.max(0, glass.radius ** 2 - (x - glass.x) ** 2));
		const offset = y - glass.y;
		return Math.abs(offset) >= half ? y : glass.y + half * Math.sign(offset) * Math.sqrt(Math.abs(offset / half));
	};
	return layers([
		rows({ from: 2, to: 400, gap: 7, bend, attrs: 'stroke-width="1.8"', segments: 128 }),
		at(glass.x, glass.y, circle(glass.radius + 2, 'stroke-width="3.5"') + circle(glass.radius + 13, `${mark} stroke-width="6"`)),
	]);
};

const fiveUnevenParts = () => {
	const [inner, outer, seam] = [150, 286, 0.016];
	const shares = [0.35, 0.3, 0.15, 0.1, 0.1];
	const rings = (gap: number, attrs = '') => times(Math.ceil((outer - 154) / gap), (i) => circle(154 + i * gap, attrs));
	const spokes = (from: number, to: number) => times(Math.ceil((to - from) / 0.021), (i) => path(segment(polar(inner, from + i * 0.021), polar(outer, from + i * 0.021))));
	const cuts = [
		() => rings(6.5),
		() => lathe({ inner: 152, outer: 284, lobes: 22, waves: 1, step: 2, attrs: 'stroke-width="1.4"' }),
		spokes,
		() => guilloche(218, 62, 36, 3),
		() => rings(14, `${mark} stroke-width="6"`),
	];
	const arc = each(shares.length, (i) => {
		const start = Math.PI * (1 + shares.slice(0, i).reduce((sum, share) => sum + share, 0));
		const [from, to] = [start + seam, start + shares[i] * Math.PI - seam];
		const part = sector(inner, outer, from, to);
		return clip(path(part), cuts[i](from, to)) + path(part, `stroke-width="3" ${i === 4 ? mark : ''}`);
	});
	return (
		at(middle.x, 338, layers([...arc, circle(128, 'stroke-width="1.2"'), ticks(118, 12, 100, 1.6), circle(26, 'fill="currentColor"')])) +
		layers([path('M0 338H640', 'stroke-width="3"'), rect(coverWidth, 60, `y="340" ${groundFill} stroke="none"`) + rows({ from: 350, to: 400, gap: 8 })])
	);
};

const principalFrom = (x: number) => 54 + 296 * (1 - (Math.max(0, x) / coverWidth) ** 2.1);

const interestThenPrincipal = () => {
	const divide = across((x) => [x, principalFrom(x)], 16);
	const waves = rows({ from: -60, to: 420, gap: 9, bend: (x, y) => y + 9 * Math.sin((x / 106) * turn + y * 0.05), attrs: 'stroke-width="1.5"', segments: 30 });
	const bars = Array.from({ length: 80 }, (_, i): [Point, Point] => [[4 + i * 8, principalFrom(4 + i * 8)], [4 + i * 8, coverHeight]]);
	return layers([clip(path(`${divide}V0H0Z`), waves), strokes(bars, 'stroke-width="3.4"'), path(divide, `${mark} stroke-width="8"`)]);
};

const threeSideBySide = () => {
	const edge = circle(96, 'stroke-width="4"');
	const plain = times(6, (i) => circle(84 - i * 12, `stroke-width="${i % 2 ? 1.2 : 5}"`));
	return layers([
		at(112, middle.y, edge + lathe({ inner: 14, outer: 90, lobes: 7, waves: 1, step: 1, outerSwell: 20 })),
		at(320, middle.y, edge + plain + circle(12, markFill)),
		at(528, middle.y, edge + guilloche(54, 35, 11, 5, 'stroke-width="1.4"')),
		rows({ from: 20, to: 76, gap: 8, attrs: 'opacity=".5"' }) + rows({ from: 324, to: 384, gap: 8, attrs: 'opacity=".5"' }),
	]);
};

const nearlyDoubling = () => {
	const sizes = [[13, 0, 0], [23, 0, 0], [41, 6, 1], [73, 9, 1], [130, 12, 2], [232, 18, 2]];
	const circles = each(sizes.length, (i) => {
		const [radius, lobes, step] = sizes[i];
		const left = 18 + sizes.slice(0, i).reduce((sum, [r]) => sum + r * 1.62, 0);
		const inside = i === 0
			? circle(6, markFill)
			: i === 1
				? rosette(radius - 4, 6, 0.1)
				: lathe({ inner: radius * 0.16, outer: radius - 5, lobes, waves: 1, step, outerSwell: radius * 0.1, attrs: 'stroke-width="1.35"' });
		return at(left + radius, 384 - radius, circle(radius, `${groundFill} stroke-width="3"`) + inside);
	});
	return layers([...circles, path('M0 386H640', 'stroke-width="3"')]);
};

const treeRings = () => {
	let state = 9;
	const random = () => {
		state = (state * 16807) % 2147483647;
		return state / 2147483647;
	};
	let size = 9;
	return at(214, 226, layers(each(33, (i) => {
		const radius = size;
		size += 7 + random() * 9;
		const ring = trace((angle) => {
			const wobble = radius * (1 + 0.07 * Math.sin(2 * angle + 0.6) + 0.045 * Math.sin(3 * angle + i * 0.06) + 0.018 * Math.sin(7 * angle + i * 0.2));
			return [wobble * 1.16 * Math.cos(angle) + i * 3.1, wobble * Math.sin(angle) - i * 0.8];
		}, 0, turn, 22, true);
		return path(ring, i === 14 ? `${mark} stroke-width="5"` : `stroke-width="${[1, 1.2, 3.4, 1, 1.8][i % 5]}"`);
	})));
};

const tightWeave = () => {
	const size = 84;
	const blocks = each(100, (i) => {
		const [column, row] = [(i % 10) - 1, Math.floor(i / 10) - 3];
		const [left, top] = [column * size, row * size];
		const threads = Array.from({ length: 6 }, (_, thread): [Point, Point] => {
			const along = 7 + thread * 14;
			return (column + row) & 1 ? [[left + 2, top + along], [left + size - 2, top + along]] : [[left + along, top + 2], [left + along, top + size - 2]];
		});
		return strokes(threads, column === 4 && row === 2 ? `${mark} stroke-width="6"` : 'stroke-width="2.4"');
	});
	return group('transform="rotate(45 320 200)"', layers(blocks));
};

const sameScallopAgain = () => {
	const radius = 54;
	return layers(each(80, (i) => {
		const [column, row] = [(i % 8) - 1, Math.floor(i / 8)];
		const fill = column === 3 && row === 4 ? 'fill="var(--mark)"' : groundFill;
		const rings = [43, 33, 23, 13].map((r) => circle(r, 'stroke-width="1.5"')).join('');
		return at(column * radius * 2 + (row & 1 ? radius : 0) + 10, 10 + row * radius * 0.96, circle(radius, `${fill} stroke-width="3"`) + rings);
	}));
};

const spentDown = () => {
	const [rowHeight, length, swell, overlap] = [67, 160, 36, 10];
	const firstLeft = 4;
	const shift = (row: number) => (row % 2 ? length / 2 : 0);
	const weave = (row: number) =>
		group(`transform="translate(${-shift(row)} 0)"`, ribbon({ top: row * rowHeight - overlap, bottom: (row + 1) * rowHeight + overlap, length, waves: 2, strands: 7, swell, width: coverWidth + length }));
	const waterline = across((x) => [x, firstLeft * rowHeight - overlap - 7 + (swell * (1 + Math.cos(((x + shift(firstLeft)) / length) * turn))) / 2], 16);
	return layers([
		group('opacity=".3" stroke-width="1"', times(firstLeft, weave)),
		group('stroke-width="1.7"', times(2, (i) => weave(firstLeft + i))),
		path(waterline, `${mark} stroke-width="6"`),
	]);
};

const onePosingAsTheOther = () => {
	const rays = (x: number) => strokes(
		Array.from({ length: 120 }, (_, i): [Point, Point] => {
			const [near, far] = [polar(24, (i / 120) * turn), polar(560, (i / 120) * turn)];
			return [[x + near[0], middle.y + near[1]], [x + far[0], middle.y + far[1]]];
		}),
		'stroke-width="1.7"',
	);
	return layers([rays(286), rays(354), circle(24, `${groundFill} stroke-width="4"`, 286, middle.y) + circle(24, markFill, 354, middle.y)]);
};

export const covers: Record<string, Cover> = {
	'zero-sum-budgeting': { tone: 'indigo', draw: everySliceFilled },
	'bills-that-dont-come-every-month': { tone: 'deep', draw: unevenSwells },
	'emergency-fund': { tone: 'paper', draw: wallsAroundACore },
	'budgeting-when-pay-changes': { tone: 'indigo', draw: looseAndTight },
	'sharing-money-with-someone': { tone: 'paper', draw: twoThatOverlap },
	'when-the-money-doesnt-stretch': { tone: 'blue', draw: netPulledThin },
	'reading-your-pay-stub': { tone: 'deep', draw: shorterStrips },
	'tax-withholding-and-your-w-4': { tone: 'indigo', draw: squaresTurningIn },
	'tax-records-worth-keeping': { tone: 'paper', draw: drawerOfSeals },
	'how-credit-card-interest-is-worked-out': { tone: 'deep', draw: wideningSpiral },
	'two-ways-to-pay-off-several-debts': { tone: 'blue', draw: twoRoutes },
	'what-your-credit-report-says': { tone: 'paper', draw: broughtUpClose },
	'credit-scores-and-what-moves-them': { tone: 'indigo', draw: fiveUnevenParts },
	'how-a-loan-payment-splits': { tone: 'paper', draw: interestThenPrincipal },
	'buying-a-car-loan-cash-or-lease': { tone: 'deep', draw: threeSideBySide },
	'compound-interest-with-real-numbers': { tone: 'indigo', draw: nearlyDoubling },
	'retirement-accounts-in-plain-words': { tone: 'blue', draw: treeRings },
	'where-savings-sit-and-whats-insured': { tone: 'deep', draw: tightWeave },
	'subscriptions-and-recurring-charges': { tone: 'paper', draw: sameScallopAgain },
	'gift-cards-and-the-money-left-on-them': { tone: 'indigo', draw: spentDown },
	'spotting-payment-scams': { tone: 'blue', draw: onePosingAsTheOther },
};

export const coverFor = (slug: string) => {
	const cover = covers[slug];
	if (!cover) throw new Error(`The Learn article "${slug}" needs a cover in src/lib/art/covers.ts`);
	return { tone: cover.tone, markup: engrave(slug, () => lines(cover.draw(), 'stroke-width="1.3"')) };
};
