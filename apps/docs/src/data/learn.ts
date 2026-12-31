export const paycheckCents = 320000;

export const balanceStates = [
  { label: "Too little assigned", assigned: 290000 },
  { label: "Adds up", assigned: paycheckCents },
  { label: "Too much assigned", assigned: 335000 },
];

export type Frequency = 12 | 6 | 4 | 2 | 1;
export type Bill = { label: string; amountCents: number; perYear: Frequency; dueInMonths: number; savedCents: number };

export const frequencies: { perYear: Frequency; label: string }[] = [
  { perYear: 12, label: "Every month" },
  { perYear: 6, label: "Every 2 months" },
  { perYear: 4, label: "Every quarter" },
  { perYear: 2, label: "Twice a year" },
  { perYear: 1, label: "Every year" },
];

export const bills: Bill[] = [
  { label: "Car insurance", amountCents: 72000, perYear: 2, dueInMonths: 4, savedCents: 0 },
  { label: "Car registration", amountCents: 10000, perYear: 1, dueInMonths: 12, savedCents: 0 },
];

export const dueWithinCycle = (b: Bill) => Math.min(Math.max(1, b.dueInMonths), 12 / b.perYear);

export const billMath = (b: Bill) => {
  const perYear = b.amountCents * b.perYear;
  const steady = Math.ceil(perYear / 12);
  const remaining = Math.max(0, b.amountCents - b.savedCents);
  return {
    perYear,
    steady,
    extra: steady * 12 - perYear,
    remaining,
    untilNext: remaining === 0 ? 0 : Math.ceil(remaining / dueWithinCycle(b)),
  };
};

export const sawtooth = { billCents: 72000, monthlyCents: 12000, dueMonths: [6, 12] };

export const unexpected = [
  { label: "Vehicle repair or replacement", percent: 30 },
  { label: "House or appliance repair", percent: 22 },
  { label: "Major medical", percent: 21 },
];
