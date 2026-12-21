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

export type RegisterEntry = {
  date: string;
  payee: string;
  transfer?: "to" | "from";
  envelope: string;
  amount: number;
  status: "reconciled" | "cleared" | "uncleared";
};

export const register = {
  account: "Checking",
  openingBalance: 1842.61,
  rows: [
    { date: "Dec 1", payee: "Northwind Payroll", envelope: "Income", amount: 2656.0, status: "reconciled" },
    { date: "Dec 1", payee: "Landlord", envelope: "Rent", amount: -1650.0, status: "reconciled" },
    { date: "Dec 2", payee: "Savings", transfer: "to", envelope: "", amount: -400.0, status: "cleared" },
    { date: "Dec 6", payee: "Fresh Market", envelope: "Split, 2 lines", amount: -96.4, status: "cleared" },
    { date: "Dec 9", payee: "Shell", envelope: "Gas", amount: -41.18, status: "cleared" },
    { date: "Dec 13", payee: "Corner Cafe", envelope: "Dining out", amount: -14.75, status: "uncleared" },
  ] satisfies RegisterEntry[],
};

export const bills = {
  upcoming: [
    { date: "Dec 15", name: "Electric", route: "Checking → Electric", amount: 88.36, about: true },
    { date: "Dec 18", name: "Music streaming", route: "Visa → Subscriptions", amount: 10.99, about: false },
  ],
  all: [
    { name: "Rent", amount: 1650.0, about: false, when: "1st of month", posting: "Auto-post", next: "Jan 1" },
    { name: "Phone", amount: 45.0, about: false, when: "2nd of month", posting: "Auto-post", next: "Jan 2" },
    { name: "Electric", amount: 90.0, about: true, when: "15th of month", posting: "Confirm first", next: "Dec 15" },
  ],
};

const japan = { saved: 2310, target: 6000, perPaycheck: 735.46, paychecksPerMonth: 2 };

const finishMonth = (g: { saved: number; target: number; perPaycheck: number; paychecksPerMonth: number }) =>
  monthName(today.month + Math.ceil((toCents(g.target) - toCents(g.saved)) / (toCents(g.perPaycheck) * g.paychecksPerMonth)));

export const goals = [
  { name: "New laptop", saved: laptop.saved, target: laptop.target, status: `On track for ${finishMonth(laptop)}` },
  { name: "Japan trip", saved: japan.saved, target: japan.target, status: `On track for ${finishMonth(japan)}` },
];
