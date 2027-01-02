import { lace, laceShifts, ring as engravedRing, ringTurns as turnsOf, rosette } from './engrave.ts';

export const coverTones = ['indigo', 'blue', 'violet'] as const;

const width = 640;
const height = 400;

const hash = (text: string) => [...text].reduce((value, letter) => Math.imul(value ^ letter.codePointAt(0)!, 16777619) >>> 0, 2166136261);

const picker = (seed: string) => {
	let state = hash(seed);
	return (low: number, high: number) => {
		state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
		return low + Math.floor((state / 2 ** 32) * (high - low + 1));
	};
};

export const coverEngraving = (seed: string) => {
	const pick = picker(seed);
	const tone = coverTones[pick(0, coverTones.length - 1)];
	const dial = { x: [200, 320, 440][pick(0, 2)], y: height / 2, radius: pick(118, 146) };
	const swing = pick(10, 20);
	const period = pick(5, 9) * 32;
	const rows = 9;
	const waveStrands = 4;
	const wave = lace(width + period, 0, swing, period);
	const waveShifts = Array.from({ length: rows * waveStrands }, (_, i) => ({
		x: laceShifts(period, waveStrands)[i % waveStrands],
		y: Math.round(((Math.floor(i / waveStrands) + 0.5) / rows) * height * 10) / 10,
	}));
	const ringPetals = pick(20, 44);
	const ring = engravedRing(dial.x, dial.y, dial.radius - 24, 11, ringPetals);
	const ringTurns = turnsOf(ringPetals, 7);
	const petals = rosette(dial.x, dial.y, dial.radius - 42, pick(7, 16));
	return { width, height, tone, dial, wave, waveShifts, ring, ringTurns, petals };
};
