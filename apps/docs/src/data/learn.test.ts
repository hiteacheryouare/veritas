import assert from "node:assert/strict";
import { test } from "node:test";
import { balanceStates, billMath, bills, overspending, paycheckCents, plan, sawtooth } from "./learn.ts";

test("the worked example assigns the whole paycheck, as in Fred's ZS-3", () => {
  assert.equal(paycheckCents, 320000);
  assert.equal(plan.reduce((a, e) => a + e.cents, 0), paycheckCents);
  assert.equal(plan.find((e) => e.label === "Car insurance")!.cents * 12, 144000);
  assert.equal(balanceStates.find((s) => s.assigned === paycheckCents)?.label, "Adds up");
});

test("overspending groceries by $30 matches the three outcomes in ZS-3", () => {
  const over = overspending.spentCents - overspending.budgetedCents;
  assert.equal(over, 3000);
  const fun = plan.find((e) => e.label === overspending.coverFrom)!.cents;
  assert.equal(fun - over, 17000);
  assert.equal(paycheckCents - over, 317000);
});

test("bills that don't come monthly divide and round up as in ZS-1.9", () => {
  const [insurance, registration] = bills.map(billMath);
  assert.deepEqual([insurance.perYear, insurance.steady, insurance.untilNext], [144000, 12000, 18000]);
  assert.deepEqual([registration.steady, registration.steady * 12, registration.extra], [834, 10008, 8]);
  assert.equal(sawtooth.monthlyCents, insurance.steady);
  assert.equal(sawtooth.monthlyCents * sawtooth.dueMonths[0], sawtooth.billCents);
});

test("an envelope that already holds the bill needs nothing more before it's due", () => {
  assert.equal(billMath({ ...bills[0], savedCents: 72000 }).untilNext, 0);
  assert.equal(billMath({ ...bills[0], savedCents: 36000 }).untilNext, 9000);
});
