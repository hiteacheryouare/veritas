import { dollars } from '../../lib/format.ts';

export const parseCents = (text: string): number | null => {
	const cleaned = text.replace(/[$,\s−-]/g, '');
	if (cleaned === '') return 0;
	const match = /^(\d*)(?:\.(\d*))?$/.exec(cleaned);
	if (!match || cleaned === '.') return null;
	const digits = (match[2] ?? '').padEnd(3, '0');
	const roundUp = Number(digits[2]) >= 5 ? 1 : 0;
	return Number(match[1] || '0') * 100 + Number(digits.slice(0, 2)) + roundUp;
};

export const clamp = (n: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, n));

export const showCents = (cents: number, digits = 2) => dollars(cents / 100, digits);
export const plainCents = (cents: number) => (cents / 100).toFixed(2);

export const enhance = (widget: HTMLElement) => {
	widget.querySelector<HTMLElement>(':scope > .live')?.removeAttribute('hidden');
	widget.querySelector<HTMLElement>(':scope > .fallback')?.setAttribute('hidden', '');
	widget.dataset.enhanced = '';
};

export const showPercent = (ratio: number | null, digits = 0) => (ratio === null ? '–' : `${(ratio * 100).toFixed(digits)}%`);

export const readCents = (input: HTMLInputElement, max = 100000000) => Math.min(parseCents(input.value) ?? 0, max);
