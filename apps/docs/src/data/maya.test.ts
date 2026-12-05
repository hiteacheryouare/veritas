import assert from "node:assert/strict";
import { test } from "node:test";
import { ledgerThrough, simulate, sumRows } from "../scripts/learn/rollover.ts";
import { percentTenths } from "../scripts/learn/cents.ts";
import { compareMethods } from "../scripts/learn/compare.ts";
import { balanceStates, billMath, bills, compare, envelopes, extraBills, groupTotal, paycheckCents, rollover } from "./maya.ts";

test("Maya's plan assigns the whole paycheck", () => {
  assert.equal(envelopes.reduce((a, e) => a + e.cents, 0), paycheckCents);
  assert.deepEqual([groupTotal("needs"), groupTotal("wants"), groupTotal("savings")], [260000, 80000, 60000]);
  assert.deepEqual([percentTenths(260000, paycheckCents), percentTenths(80000, paycheckCents), percentTenths(60000, paycheckCents)], [650, 200, 150]);
  assert.equal(balanceStates[1].assigned, paycheckCents);
});

test("the irregular bills envelope equals the calculator's steady total", () => {
  const rows = bills.map(billMath);
  assert.equal(rows.reduce((a, r) => a + r.perYear, 0), 240000);
  assert.equal(rows.reduce((a, r) => a + r.steady, 0), envelopes.find((e) => e.id === "irregular")!.cents);
  assert.deepEqual(rows.map((r) => r.untilNext), [24000, 3000, 3000, 5500]);
  assert.equal(rows.reduce((a, r) => a + r.untilNext, 0), 35500);
  const water = billMath(extraBills[1]);
  assert.deepEqual([water.perYear, water.steady, water.extra, water.untilNext], [100000, 8334, 8, 12500]);
  assert.equal(billMath(extraBills[0]).steady, 4000);
});

test("the rollover default path matches Fred's table", () => {
  const run = simulate(rollover, 36000, "fun");
  const jan = run.months[0];
  assert.deepEqual(jan.before.map((r) => r.available), [3000, -6000, 6000]);
  assert.equal(jan.moved, 6000);
  assert.deepEqual(jan.after.map((r) => [r.budgeted, r.available]), [[50000, 3000], [36000, 0], [44000, 0]]);
  assert.deepEqual(run.months[1].after.map((r) => [r.carriedIn, r.available]), [[3000, 5000], [0, 2500], [0, 8000]]);
  assert.deepEqual(run.months[2].after.map((r) => [r.carriedIn, r.available]), [[5000, 3000], [2500, 1500], [8000, 13000]]);
  assert.deepEqual([run.assigned, run.spent, run.left, run.taken], [390000, 372500, 17500, 0]);
});

test("the rollover's other paths close the identity", () => {
  const groceries = simulate(rollover, 36000, "groceries");
  assert.equal(groceries.months[0].moved, 3000);
  assert.equal(groceries.months[0].shortfall, 3000);
  assert.equal(groceries.months[2].after[0].available, 0);

  const none = simulate(rollover, 36000, "none");
  assert.equal(none.months[0].nextPaycheck, 394000);
  assert.equal(none.left, 23500);

  for (const dining of [20000, 30000, 36000, 50000]) {
    for (const from of ["fun", "groceries", "none"]) {
      const run = simulate(rollover, dining, from);
      assert.equal(run.assigned - run.spent + run.taken, run.left, `${dining} ${from}`);
      for (const m of run.months.slice(1)) assert.equal(m.shortfall, 0);
    }
  }
});

test("the methods compare as Fred specified at the default dining amount", () => {
  const r = compareMethods(compare, 36000);
  assert.deepEqual([r.zeroSum.over, r.zeroSum.trip, r.zeroSum.saved], [6000, 14000, 54000]);
  assert.deepEqual([r.rule.needs, r.rule.wants, r.rule.savings], [260000, 86000, 54000]);
  assert.deepEqual([r.rule.needsTenths, r.rule.wantsTenths, r.rule.savingsTenths], [650, 215, 135]);
  assert.deepEqual([r.rule.needsGap, r.rule.wantsGap, r.rule.savingsGap], [60000, -34000, -26000]);
  assert.equal(r.leftover.left, 74000);
  const max = compareMethods(compare, 50000);
  assert.deepEqual([max.zeroSum.over, max.zeroSum.trip], [20000, 0]);
  for (let d = compare.dining.min; d <= compare.dining.max; d += compare.dining.step) {
    const x = compareMethods(compare, d);
    assert.equal(x.rule.needs + x.rule.wants + x.rule.savings, compare.paycheckCents);
    assert.ok(x.zeroSum.trip >= 0);
  }
});

test("the rollover identity matches the table it sits under, on every path", () => {
  for (const cover of ["fun", "groceries", "none"]) {
    for (const dining of [rollover.dining.min, rollover.dining.initial, rollover.dining.max]) {
      const run = simulate(rollover, dining, cover);
      run.months.forEach((month, i) => {
        assert.equal(ledgerThrough(run, i).left, sumRows(month.after, "available"), `${cover} ${dining} ${month.name}`);
      });
    }
  }
});
