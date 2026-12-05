export type Envelope = { name: string; budgeted: number; spent: number };
export type Allocation = { name: string; amount: number; tone: string };

const monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const monthName = (index: number) => monthNames[((index % 12) + 12) % 12];

export const today = { year: 2026, month: 11, day: 15 };
export const thisMonth = monthName(today.month);
export const lastMonth = monthName(today.month - 1);

export const income = {
  month: lastMonth,
  sources: { Paycheck: 5312.0, "Interest income": 100.0 },
  paychecks: [2656.0, 2656.0],
};

export const spending = {
  month: lastMonth,
  groups: {
    "Housing and utilities": { Rent: 1650.0, Electric: 88.36, Internet: 70.0, Phone: 45.0 },
    Everyday: { Groceries: 640.12, "Dining out": 401.38, Gas: 221.0, Household: 140.0 },
    Personal: { Gifts: 850.0, Hobbies: 211.18, Clothing: 180.0, Subscriptions: 38.0 },
  } as Record<string, Record<string, number>>,
  ends: { "Loan interest": 83.4 } as Record<string, number>,
};

export const notSpending: Record<string, number> = { "Debt paydown": 328.6, Savings: 400.0 };

export const flowTones: Record<string, string> = {
  Paycheck: "income",
  "Interest income": "income",
  Income: "income",
  "Housing and utilities": "housing",
  Everyday: "everyday",
  Personal: "personal",
  "Loan interest": "interest",
  "Debt paydown": "debt",
  Savings: "savings",
  Unallocated: "unallocated",
};

export const envelopes = {
  month: thisMonth,
  group: "Everyday",
  rows: [
    { name: "Groceries", budgeted: 412.0, spent: 318.62 },
    { name: "Dining out", budgeted: 180.0, spent: 214.75 },
    { name: "Gas", budgeted: 140.0, spent: 96.1 },
    { name: "Household", budgeted: 60.0, spent: 51.2 },
  ] satisfies Envelope[],
};

export const paycheckSplit = {
  label: "Paycheck, December 1",
  amount: 2656.0,
  allocations: [
    { name: "Rent", amount: 825.0, tone: "indigo" },
    { name: "Groceries", amount: 206.0, tone: "secondary" },
    { name: "Dining out", amount: 90.0, tone: "sky" },
    { name: "Gas", amount: 70.0, tone: "sky-light" },
    { name: "Japan trip", amount: 735.46, tone: "green" },
    { name: "New laptop", amount: 95.0, tone: "mint" },
    { name: "Savings", amount: 634.54, tone: "mint-light" },
  ] satisfies Allocation[],
};

const laptop = { saved: 1120, target: 1500, perPaycheck: 95, paychecksPerMonth: 2 };

export const toCents = (n: number) => Math.round(n * 100);

export const laptopGoal = {
  ...laptop,
  finishMonth: (() => {
    const remaining = toCents(laptop.target) - toCents(laptop.saved);
    const monthly = toCents(laptop.perPaycheck) * laptop.paychecksPerMonth;
    return monthName(today.month + Math.ceil(remaining / monthly));
  })(),
};

const netWorthByMonthEnd = [49048.0, 50102.0, 51240.0, 52410.0, 53644.0, 54670.0];

export const netWorth = {
  byMonthEnd: netWorthByMonthEnd.map((value, i, all): [string, number] => [monthName(today.month - all.length + i), value]),
};

const cents = (n: number) => Math.round(n * 100) / 100;
export const sum = (values: Iterable<number>) => cents([...values].reduce((a, b) => a + b, 0));

export const totals = (() => {
  const totalIncome = sum(Object.values(income.sources));
  const groups: Record<string, number> = {
    ...Object.fromEntries(Object.entries(spending.groups).map(([name, leaves]) => [name, sum(Object.values(leaves))])),
    ...spending.ends,
  };
  const expenses = sum(Object.values(groups));
  const netProfit = cents(totalIncome - expenses);
  const unallocated = cents(netProfit - sum(Object.values(notSpending)));
  const groceries = envelopes.rows.find((e) => e.name === "Groceries")!;
  const first = netWorth.byMonthEnd[0][1];
  const last = netWorth.byMonthEnd.at(-1)![1];
  return {
    income: totalIncome,
    groups,
    expenses,
    netProfit,
    unallocated,
    groceriesLeft: cents(groceries.budgeted - groceries.spent),
    netWorth: last,
    netWorthChange: cents(last - first),
  };
})();
