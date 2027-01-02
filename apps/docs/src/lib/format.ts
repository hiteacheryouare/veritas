const formatters = new Map<number, Intl.NumberFormat>();

const formatter = (digits: number) => {
	const made = formatters.get(digits) ?? new Intl.NumberFormat('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits });
	formatters.set(digits, made);
	return made;
};

const MINUS = '−';

export const dollars = (amount: number, digits = 2) => `${amount < 0 ? MINUS : ''}$${formatter(digits).format(Math.abs(amount))}`;

export const longDate = (date: Date) => date.toLocaleDateString('en-US', { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' });
