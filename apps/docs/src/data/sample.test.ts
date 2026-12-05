import assert from "node:assert/strict";
import { test } from "node:test";
import { envelopes, income, laptopGoal, notSpending, paycheckSplit, spending, sum, toCents, totals } from "./sample.ts";

test("November adds up to the figures Fred checked", () => {
  assert.equal(totals.income, 5412.0);
  assert.equal(totals.expenses, 4618.44);
  assert.equal(totals.netProfit, 793.56);
  assert.equal(totals.unallocated, 64.96);
  assert.deepEqual(totals.groups, {
    "Housing and utilities": 1853.36,
    Everyday: 1402.5,
    Personal: 1279.18,
    "Loan interest": 83.4,
  });
});

test("the Sankey's outflows sum exactly to income", () => {
  const outflows = sum([...Object.values(totals.groups), ...Object.values(notSpending), totals.unallocated]);
  assert.equal(outflows, totals.income);
});

test("envelope spending ties to the Sankey, or the two show different months on purpose", () => {
  if (envelopes.month === spending.month) {
    const leaves = spending.groups[envelopes.group];
    for (const row of envelopes.rows) assert.equal(row.spent, leaves[row.name], row.name);
  } else {
    assert.deepEqual([envelopes.month, spending.month], ["December", "November"]);
  }
});

test("the paycheck split assigns every dollar", () => {
  assert.equal(sum(paycheckSplit.allocations.map((a) => a.amount)), paycheckSplit.amount);
  assert.equal(sum(income.paychecks), income.sources.Paycheck);
});

test("two paychecks fund the everyday envelopes the page shows", () => {
  for (const name of ["Groceries", "Dining out", "Gas"]) {
    const perPaycheck = paycheckSplit.allocations.find((a) => a.name === name)!.amount;
    const envelope = envelopes.rows.find((e) => e.name === name)!;
    assert.equal(toCents(perPaycheck) * income.paychecks.length, toCents(envelope.budgeted), name);
  }
});

test("two paychecks fund exactly one month of rent", () => {
  const perPaycheck = paycheckSplit.allocations.find((a) => a.name === "Rent")!.amount;
  assert.equal(toCents(perPaycheck) * income.paychecks.length, toCents(spending.groups["Housing and utilities"].Rent));
});

test("the laptop goal is funded by the split and finishes in February", () => {
  assert.equal(laptopGoal.perPaycheck, paycheckSplit.allocations.find((a) => a.name === "New laptop")!.amount);
  assert.equal(laptopGoal.finishMonth, "February");
});

test("the answers match their sources", () => {
  assert.equal(totals.groceriesLeft, 93.38);
  assert.equal(totals.netWorth, 54670.0);
  assert.equal(totals.netWorthChange, 5622.0);
});
