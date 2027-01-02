export const parseRate = (text: string): number | null => {
	const cleaned = text.replace(/[%\s]/g, '');
	if (cleaned === '') return 0;
	if (!/^\d*(\.\d*)?$/.test(cleaned) || cleaned === '.') return null;
	return Math.round(Number(cleaned) * 1000);
};

export const showRate = (milli: number) => `${(milli / 1000).toLocaleString('en-US', { maximumFractionDigits: 3 })}%`;
export const plainRate = (milli: number) => String(milli / 1000);

export const parseWhole = (text: string, low: number, high: number, fallback: number) => {
	const n = Math.round(Number(text.replace(/[,\s]/g, '')));
	return Number.isFinite(n) && text.trim() !== '' ? Math.min(high, Math.max(low, n)) : fallback;
};
