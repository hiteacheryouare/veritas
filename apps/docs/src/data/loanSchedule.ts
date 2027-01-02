import { showCents } from '../scripts/learn/cents.ts';

export interface Loan { principalCents: number; rateMilli: number; months: number; extraCents: number }
export interface Month { month: number; interestCents: number; principalCents: number; balanceCents: number }

const divideRounded = (numerator: number, denominator: number) => Math.floor((2 * numerator + denominator) / (2 * denominator));

export const monthlyInterest = (balanceCents: number, rateMilli: number) => divideRounded(balanceCents * rateMilli, 1_200_000);

export const monthlyPayment = ({ principalCents, rateMilli, months }: Loan) => {
	if (rateMilli === 0) return Math.ceil(principalCents / months);
	const r = rateMilli / 1_200_000;
	return Math.round((principalCents * r) / (1 - (1 + r) ** -months));
};

export const amortize = (loan: Loan) => {
	const payment = monthlyPayment(loan);
	const rows: Month[] = [];
	let balance = loan.principalCents;
	while (balance > 0 && rows.length < 1200) {
		const month = rows.length + 1;
		const interestCents = monthlyInterest(balance, loan.rateMilli);
		const planned = payment + loan.extraCents - interestCents;
		const principalCents = month === loan.months || planned >= balance ? balance : Math.max(planned, 0);
		balance -= principalCents;
		rows.push({ month, interestCents, principalCents, balanceCents: balance });
	}
	return { payment, rows };
};

export const sum = (rows: Month[], key: 'interestCents' | 'principalCents') => rows.reduce((total, row) => total + row[key], 0);

export const byYear = (rows: Month[]) => Array.from({ length: Math.ceil(rows.length / 12) }, (_, year) => {
	const months = rows.slice(year * 12, year * 12 + 12);
	return { year: year + 1, interestCents: sum(months, 'interestCents'), principalCents: sum(months, 'principalCents'), balanceCents: months.at(-1)!.balanceCents };
});

export const yearLine = (y: ReturnType<typeof byYear>[number]) => `Year ${y.year}: ${showCents(y.principalCents)} toward the balance and ${showCents(y.interestCents)} of interest, with ${showCents(y.balanceCents)} left to pay.`;

export const carLoan: Loan = { principalCents: 2_500_000, rateMilli: 7500, months: 60, extraCents: 0 };
