export type Envelope = { name: string; budgeted: number; spent: number };
export type Allocation = { name: string; amount: number; color: string };

export const income = {
  sources: { Paycheck: 5312.0, "Interest income": 100.0 },
  paychecks: [2656.0, 2656.0],
};

export const spending = {
  "Housing and utilities": { Rent: 1650.0, Electric: 88.36, Internet: 70.0, Phone: 45.0 },
  Everyday: { Groceries: 640.12, "Dining out": 401.38, Gas: 221.0, Household: 140.0 },
  Personal: { Gifts: 850.0, Hobbies: 211.18, Clothing: 180.0, Subscriptions: 38.0 },
  "Loan interest": 83.4,
};

export const notSpending = { "Debt paydown": 328.6, Savings: 400.0 };

export const everyday: Envelope[] = [
  { name: "Groceries", budgeted: 412.0, spent: 318.62 },
  { name: "Dining out", budgeted: 180.0, spent: 214.75 },
  { name: "Gas", budgeted: 140.0, spent: 96.1 },
  { name: "Household", budgeted: 60.0, spent: 51.2 },
];

export const paycheckSplit = {
  label: "Paycheck, November 14",
  amount: 2656.0,
  allocations: [
    { name: "Rent", amount: 1650.0, color: "#23169c" },
    { name: "Groceries", amount: 206.0, color: "#007ea7" },
    { name: "Dining out", amount: 90.0, color: "#2f9bc4" },
    { name: "Gas", amount: 70.0, color: "#63b9da" },
    { name: "Japan trip", amount: 335.46, color: "#1fae6f" },
    { name: "New laptop", amount: 95.0, color: "#56e39f" },
    { name: "Savings", amount: 209.54, color: "#9aefc6" },
  ] satisfies Allocation[],
};

export const laptopGoal = { saved: 1120, target: 1500, onTrackFor: "March" };

export const netWorth = {
  byMonth: [
    ["June", 49048.0],
    ["July", 50102.0],
    ["August", 51240.0],
    ["September", 52410.0],
    ["October", 53644.0],
    ["November", 54670.0],
  ] as [string, number][],
};

const cents = (n: number) => Math.round(n * 100) / 100;
export const sum = (values: Iterable<number>) => cents([...values].reduce((a, b) => a + b, 0));

export const totals = (() => {
  const totalIncome = sum(Object.values(income.sources));
  const groups = Object.fromEntries(
    Object.entries(spending).map(([name, v]) => [name, typeof v === "number" ? v : sum(Object.values(v))]),
  );
  const expenses = sum(Object.values(groups));
  const netProfit = cents(totalIncome - expenses);
  const unallocated = cents(netProfit - sum(Object.values(notSpending)));
  const groceries = everyday.find((e) => e.name === "Groceries")!;
  const first = netWorth.byMonth[0][1];
  const last = netWorth.byMonth.at(-1)![1];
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

export const money = (n: number, digits = 2) =>
  n.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits });
