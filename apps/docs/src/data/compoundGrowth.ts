import { showCents } from '../scripts/learn/cents.ts';
import { monthlyInterest } from './loanSchedule.ts';

export interface Saving { startCents: number; monthlyCents: number; rateMilli: number; years: number }
export interface SavingYear { year: number; balanceCents: number; depositedCents: number; interestCents: number }

export const grow = ({ startCents, monthlyCents, rateMilli, years }: Saving): SavingYear[] => {
	let balance = startCents;
	let deposited = startCents;
	const out: SavingYear[] = [];
	for (let month = 1; month <= years * 12; month++) {
		balance += monthlyInterest(balance, rateMilli) + monthlyCents;
		deposited += monthlyCents;
		if (month % 12 === 0) out.push({ year: month / 12, balanceCents: balance, depositedCents: deposited, interestCents: balance - deposited });
	}
	return out;
};

export const payDown = (balanceCents: number, rateMilli: number, paymentCents: number) => {
	let balance = balanceCents;
	let interest = 0;
	let months = 0;
	while (balance > 0 && months < 1200) {
		const charged = monthlyInterest(balance, rateMilli);
		if (paymentCents <= charged) return { months: Infinity, interestCents: Infinity };
		interest += charged;
		balance = Math.max(0, balance + charged - paymentCents);
		months++;
	}
	return { months, interestCents: interest };
};

export const savingLine = (y: SavingYear) => `Year ${y.year}: ${showCents(y.balanceCents)} in the account, ${showCents(y.depositedCents)} of it put in and ${showCents(y.interestCents)} of interest.`;

export const savingExample: Saving = { startCents: 100_000, monthlyCents: 10_000, rateMilli: 4000, years: 30 };
export const cardExample = { balanceCents: 300_000, rateMilli: 21_190, paymentCents: 10_000, fasterPaymentCents: 20_000 };
