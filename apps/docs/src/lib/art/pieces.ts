import coinSvg from '../../../../../design/brand/svg/coin.svg?raw';
import { trace, turn } from './path.ts';
import { at, circle, engrave, group, guilloche, lathe, layers, lines, microprint, path, ribbonPattern, ticks, times } from './shapes.ts';

const coinPath = coinSvg.match(/ d="([^"]+)"/)![1];
const coin = (size: number, fill: string) =>
	path(coinPath, `transform="translate(${-size / 2} ${-size / 2}) scale(${Math.round((size / 64) * 100) / 100})" fill="${fill}" stroke="none"`);

const turning = (body: string, attrs: string) => group(attrs, group('class="turning"', body));
const clockwise = (body: string) => turning(body, 'class="turns"');
const counter = (body: string) => turning(body, 'class="turns back"');
const far = (body: string) => group('class="far"', body);
const rule = (radius: number, width: number) => circle(radius, `stroke-width="${width}"`);

export const medallion = () =>
	engrave('medallion', () =>
		lines(layers([
			circle(398, 'fill="var(--ground)" stroke-width="5"'),
			ticks(385, 14, 180, 2.6),
			rule(374, 1.4),
			lathe({ inner: 292, outer: 368, lobes: 20, waves: 2, step: 5, innerSwell: -10, outerSwell: 14, attrs: 'stroke-width="1.5"' }),
			rule(286, 1.4),
			rule(262, 1.4),
			microprint(269.5, 12),
			lathe({ inner: 146, outer: 256, lobes: 12, waves: 2, step: 3, outerSwell: 28, attrs: 'stroke-width="1.4"' }),
			circle(141, 'fill="var(--vt-mint)" stroke-width="4"'),
			coin(226, 'var(--vt-coin)'),
		])),
	);

export const insideTheCoin = () =>
	engrave('inside', () =>
		lines(layers([
			rule(388, 9),
			rule(402, 1.5),
			clockwise(guilloche(434, 26, 72, 4, 'stroke-width="1.4"')),
			rule(466, 1.5),
			rule(494, 1.5),
			microprint(474.5, 15),
			counter(
				lathe({ inner: 502, outer: 700, lobes: 24, waves: 1, step: 4, outerSwell: 46, attrs: 'stroke-width="1.7"' }) +
				lathe({ inner: 502, outer: 610, lobes: 24, waves: 2, step: 12, outerSwell: 22, attrs: 'stroke-width="1.1" opacity=".8"' }),
			),
			rule(706, 5),
			ticks(722, 16, 300, 3),
			rule(738, 1.5),
			clockwise(lathe({ inner: 746, outer: 900, lobes: 30, waves: 2, step: 6, outerSwell: 30, attrs: 'stroke-width="1.5"' })),
			rule(908, 5),
			rule(922, 1.5),
			lathe({ inner: 932, outer: 1180, lobes: 30, waves: 1, step: 5, outerSwell: 60, attrs: 'stroke-width="1.6"' }),
			far(rule(1188, 5)),
			far(ticks(1206, 18, 480, 3)),
			far(rule(1224, 1.5)),
			far(lathe({ inner: 1234, outer: 1560, lobes: 36, waves: 1, step: 6, outerSwell: 70, attrs: 'stroke-width="1.8"' })),
			far(rule(1568, 5)),
			far(rule(1584, 1.5)),
			far(lathe({ inner: 1594, outer: 2180, lobes: 40, waves: 1, step: 8, outerSwell: 90, attrs: 'stroke-width="2"' })),
		])),
	);

export const seal = () =>
	engrave('seal', () => lines(
		circle(98, 'fill="var(--ground)" stroke-width="3"') +
		guilloche(84, 10, 26, 4, 'stroke-width="1.2"') +
		rule(70, 1) +
		lathe({ inner: 22, outer: 67, lobes: 8, waves: 1, step: 1, outerSwell: 16, attrs: 'stroke-width="1"' }) +
		circle(20, 'fill="var(--vt-mint)" stroke-width="2"'),
	));

const scallop = (radius: number, swing: number) =>
	trace((angle) => { const r = radius + swing * Math.cos(22 * angle); return [r * Math.cos(angle), r * Math.sin(angle)]; }, 0, turn, 88, true);

export const waxSeal = () =>
	engrave('wax', () =>
		lines(layers([
			path(scallop(384, 13), 'fill="var(--ground)" stroke-width="6"'),
			path(scallop(366, 11), 'stroke-width="1.8"'),
			lathe({ inner: 236, outer: 346, lobes: 22, waves: 1, step: 2, outerSwell: 16, attrs: 'stroke-width="2"' }),
			rule(228, 4),
			rule(216, 1.8),
			coin(392, 'var(--vt-mint)'),
		])),
	);

const flapGap = 13;
const flapLines = 34;
const flapPeriod = 120;

export const flapWaves = () =>
	engrave('flap', () => {
		const wave = trace((x) => [x, 4 * Math.sin((x / flapPeriod) * turn)], 0, 2 * flapPeriod, 8);
		const slide = (y: number) => -Math.round((((y * 0.03) / turn) * flapPeriod % flapPeriod) * 10) / 10;
		const height = flapGap * flapLines;
		return `<defs><path id="flap-wave" d="${wave}"/><pattern id="flap-waves" x="50%" width="${flapPeriod}" height="${height}" patternUnits="userSpaceOnUse">${lines(times(flapLines, (i) => `<use href="#flap-wave" x="${slide(i * flapGap)}" y="${i * flapGap + 6}"/>`), 'stroke-width="1.2"')}</pattern></defs><rect width="100%" height="100%" fill="url(#flap-waves)"/>`;
	});

export const dial = () => {
	const edge = 560;
	return engrave('dial', () =>
		lines(layers([
			circle(edge, 'fill="var(--ground)" stroke-width="5"'),
			ticks(edge - 16, 16, 360, 1.6),
			ticks(edge - 22, 28, 36, 3.4),
			rule(edge - 40, 1.3),
			lathe({ inner: edge - 176, outer: edge - 46, lobes: 24, waves: 2, step: 6, outerSwell: 24, attrs: 'stroke-width="1.5"' }),
			rule(edge - 182, 4),
			rule(edge - 208, 1.3),
			microprint(edge - 201, 13),
			guilloche(edge - 240, 26, 54, 4, 'stroke-width="1.3"'),
			rule(edge - 272, 1.3),
			lathe({ inner: 40, outer: edge - 280, lobes: 12, waves: 1, step: 1, outerSwell: 76, attrs: 'stroke-width="1.3"' }),
			path(`M0 ${2 - edge}V${44 - edge}`, 'stroke="var(--vt-mint)" stroke-width="9"'),
		])),
	);
};

export interface Braid {
	height: number;
	middle: number;
	strands: number;
	opensAt: number;
	openBy: number;
	closed: number;
	open: number;
	waveLength: number;
	rise?: number;
	backwards?: boolean;
}

export const braidWidth = 1920;

export const braid = ({ middle, strands, opensAt, openBy, closed, open, waveLength, rise = 0, backwards = false }: Braid) => {
	const ease = (x: number) => {
		const u = Math.min(1, Math.max(0, (x - opensAt) / (openBy - opensAt)));
		return u * u * (3 - 2 * u);
	};
	return lines(
		times(strands, (i) => {
			const place = (i / (strands - 1)) * 2 - 1;
			return path(
				trace((x) => {
					const opened = ease(x);
					const reach = (closed + (open - closed) * opened) / 2;
					const weave = Math.sin((x / waveLength + i / strands) * turn) * reach * (1 - opened);
					return [backwards ? braidWidth - x : x, middle + rise * opened + weave + place * reach * opened];
				}, 0, braidWidth, Math.ceil((braidWidth / waveLength) * 5)),
				'vector-effect="non-scaling-stroke"',
			);
		}),
	);
};

const link = (x: number, y: number, lobes: number, waves: number, step: number) =>
	at(x, y, layers([
		rule(246, 5) + rule(236, 1.2),
		lathe({ inner: 132, outer: 230, lobes, waves, step, outerSwell: 22, attrs: 'stroke-width="1.4"' }),
		rule(126, 4) + rule(116, 1.2),
	]));

export const linkedRings = () =>
	engrave('rings', () => lines(link(310, 300, 18, 2, 3) + link(640, 340, 14, 1, 2)));

export const wovenBreak = (height: number) =>
	engrave('break', () => ribbonPattern({ top: 14, bottom: height - 14, length: 320, waves: 3, strands: 8, swell: height * 0.3 }, height));

export const footerEdge = () =>
	engrave('edge', () => ribbonPattern({ top: 2, bottom: 14, length: 48, waves: 1, strands: 4 }, 16));

export const frameEdge = (thickness: number, vertical: boolean) =>
	engrave(vertical ? 'side' : 'rim', () =>
		ribbonPattern({ top: 3, bottom: thickness - 3, length: thickness * 3, waves: 3, strands: 7, swell: thickness * 0.22 }, thickness, vertical));

const four = 'M168 0H280V246H332V330H280V400H178V330H0V252ZM178 246V122L90 246Z';

const digit = (x: number) =>
	path(four, `transform="translate(${x} 90) scale(1.05)" fill="url(#lost-lines)" fill-rule="evenodd" stroke="currentColor" stroke-width="5" stroke-linejoin="round"`);

export const fourOhFour = () =>
	engrave('lost', () => {
		const zero = lines(layers([
			rule(398, 7),
			ticks(385, 14, 180, 2.8),
			rule(374, 2),
			lathe({ inner: 276, outer: 368, lobes: 20, waves: 2, step: 5, outerSwell: 14, attrs: 'stroke-width="2"' }),
			rule(268, 2),
			rule(246, 2),
			microprint(252, 13),
			rule(238, 5),
			circle(150, 'stroke-width="2.4" stroke-dasharray="3 12" stroke-linecap="round"'),
		]));
		return `<defs><pattern id="lost-lines" width="10" height="8.5" patternUnits="userSpaceOnUse"><rect width="10" height="4.6" fill="currentColor"/></pattern></defs>${layers([digit(17), digit(873)])}<g transform="translate(620 300) scale(.6)">${zero}</g>`;
	});

