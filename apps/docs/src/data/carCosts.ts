import { amortize, sum } from './loanSchedule.ts';

const priceCents = 3_200_000;
const residualCents = 1_920_000;
const downCents = 400_000;
const rentChargeCents = 520_000;
const termMonths = 36;
const savingsApyMilli = 4000;

const yearGrowth = 1 + savingsApyMilli / 100_000;
const monthGrowth = yearGrowth ** (1 / 12);
const lostOnUpfront = (cents: number) => cents * (yearGrowth ** (termMonths / 12) - 1);
const lostOnMonthly = (cents: number) => {
	let lost = 0;
	for (let month = 1; month <= termMonths; month++) lost += cents * (monthGrowth ** (termMonths - month) - 1);
	return lost;
};

const loan = amortize({ principalCents: priceCents - downCents, rateMilli: 7500, months: 60, extraCents: 0 });
const firstThreeYears = loan.rows.slice(0, termMonths);
const depreciationCents = priceCents - residualCents;

export const car = {
	priceCents,
	residualCents,
	downCents,
	depreciationCents,
	loanPaymentCents: loan.payment,
	loanInterestCents: sum(firstThreeYears, 'interestCents'),
	loanBalanceCents: firstThreeYears.at(-1)!.balanceCents,
	loanTotalInterestCents: sum(loan.rows, 'interestCents'),
	leasePaymentCents: (depreciationCents + rentChargeCents) / termMonths,
	rentChargeCents,
	termMonths,
};

export const carOptions = [
	{ label: 'Pay cash', parts: [{ kind: 'depreciation', cents: depreciationCents }, { kind: 'given up', cents: Math.round(lostOnUpfront(priceCents)) }] },
	{ label: 'Take a loan', parts: [{ kind: 'depreciation', cents: depreciationCents }, { kind: 'interest', cents: car.loanInterestCents }, { kind: 'given up', cents: Math.round(lostOnUpfront(downCents) + lostOnMonthly(car.loanPaymentCents)) }] },
	{ label: 'Lease', parts: [{ kind: 'depreciation', cents: depreciationCents }, { kind: 'rent charge', cents: rentChargeCents }, { kind: 'given up', cents: Math.round(lostOnMonthly(car.leasePaymentCents)) }] },
].map((option) => ({ ...option, totalCents: option.parts.reduce((total, part) => total + part.cents, 0) }));
