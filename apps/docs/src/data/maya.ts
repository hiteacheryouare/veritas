export type Group = "needs" | "wants" | "savings";
export type Envelope = { id: string; label: string; group: Group; hint: string; cents: number };

export const paycheckCents = 400000;

export const envelopes: Envelope[] = [
  { id: "rent", label: "Rent", group: "needs", hint: "Rent or mortgage, due on the 1st", cents: 125000 },
  { id: "utilities", label: "Utilities & phone", group: "needs", hint: "Power, water, internet and phone", cents: 22000 },
  { id: "groceries", label: "Groceries & household", group: "needs", hint: "Food at home, cleaning, toiletries", cents: 50000 },
  { id: "transport", label: "Transport", group: "needs", hint: "Gas, transit, parking", cents: 18000 },
  { id: "loan", label: "Student loan payment", group: "needs", hint: "Minimum monthly payment", cents: 25000 },
  { id: "irregular", label: "Yearly & quarterly bills", group: "needs", hint: "Insurance, registration and a car repair estimate", cents: 20000 },
  { id: "dining", label: "Dining out", group: "wants", hint: "Restaurants, takeout, coffee", cents: 30000 },
  { id: "fun", label: "Fun & shopping", group: "wants", hint: "Clothes, hobbies, going out", cents: 50000 },
  { id: "emergency", label: "Emergency savings", group: "savings", hint: "For the bill nobody planned", cents: 40000 },
  { id: "trip", label: "Trip fund", group: "savings", hint: "A trip later this year", cents: 20000 },
];

export const groupLabels: Record<Group, string> = { needs: "Needs", wants: "Wants", savings: "Savings" };

export const groupTotal = (group: Group) =>
  envelopes.filter((e) => e.group === group).reduce((a, e) => a + e.cents, 0);

export const rollover = {
  paycheckCents,
  envelopes: [
    { id: "groceries", label: "Groceries & household", budget: 50000 },
    { id: "dining", label: "Dining out", budget: 30000 },
    { id: "fun", label: "Fun & shopping", budget: 50000 },
  ],
  months: ["January", "February", "March"],
  spending: [
    { groceries: 47000, dining: null, fun: 44000 },
    { groceries: 48000, dining: 27500, fun: 42000 },
    { groceries: 52000, dining: 31000, fun: 45000 },
  ] as Record<string, number | null>[],
  dining: { min: 20000, max: 50000, step: 2000, initial: 36000 },
  coverFrom: [
    { id: "fun", label: "Fun & shopping" },
    { id: "groceries", label: "Groceries & household" },
    { id: "none", label: "Don't cover" },
  ],
};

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
  { label: "Car insurance", amountCents: 72000, perYear: 2, dueInMonths: 3, savedCents: 0 },
  { label: "Renters insurance", amountCents: 18000, perYear: 1, dueInMonths: 6, savedCents: 0 },
  { label: "Car registration", amountCents: 12000, perYear: 1, dueInMonths: 4, savedCents: 0 },
  { label: "Car repairs (estimate)", amountCents: 66000, perYear: 1, dueInMonths: 12, savedCents: 0 },
];

export const extraBills: (Bill & { button: string })[] = [
  { button: "Add holiday gifts", label: "Holiday gifts", amountCents: 48000, perYear: 1, dueInMonths: 12, savedCents: 0 },
  { button: "Add water and sewer", label: "Water and sewer", amountCents: 25000, perYear: 4, dueInMonths: 2, savedCents: 0 },
];

export const billMath = (b: Bill) => {
  const perYear = b.amountCents * b.perYear;
  const steady = Math.ceil(perYear / 12);
  const remaining = Math.max(0, b.amountCents - b.savedCents);
  return {
    perYear,
    steady,
    extra: steady * 12 - perYear,
    remaining,
    untilNext: remaining === 0 ? 0 : Math.ceil(remaining / Math.max(1, b.dueInMonths)),
  };
};

export const compare = {
  paycheckCents,
  fixedNeeds: 240000,
  irregular: 20000,
  fun: 50000,
  plannedDining: 30000,
  plannedSavings: 60000,
  trip: 20000,
  dining: { min: 20000, max: 50000, step: 2000, initial: 36000 },
  targets: { needs: 50, wants: 30, savings: 20 },
};

export const sawtooth = { billCents: 72000, monthlyCents: 12000, dueMonths: [6, 12] };

export const unexpected = [
  { label: "Vehicle repair or replacement", percent: 30 },
  { label: "House or appliance repair", percent: 22 },
  { label: "Major medical", percent: 21 },
  { label: "Phone or computer", percent: 18 },
  { label: "Legal expenses, taxes or fines", percent: 10 },
];

export const balanceStates = [
  { label: "Under-assigned", assigned: 370000 },
  { label: "Balanced", assigned: 400000 },
  { label: "Over-assigned", assigned: 415000 },
];
