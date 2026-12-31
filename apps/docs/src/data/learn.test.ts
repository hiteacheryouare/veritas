import assert from "node:assert/strict";
import { test } from "node:test";
import { balanceStates, billMath, bills, paycheckCents, sawtooth } from "./learn.ts";

test("the three plans are measured against the $3,200.00 that arrived", () => {
  assert.equal(paycheckCents, 320000);
  assert.deepEqual(balanceStates.map((s) => paycheckCents - s.assigned), [30000, 0, -15000]);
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

test("a due date past the bill's own cycle counts as the end of that cycle", () => {
  const quarterly = { label: "", amountCents: 30000, perYear: 4 as const, dueInMonths: 12, savedCents: 0 };
  assert.equal(billMath(quarterly).untilNext, 10000);
  assert.equal(billMath({ ...quarterly, perYear: 12 }).untilNext, 30000);
  assert.equal(billMath({ ...quarterly, dueInMonths: 2 }).untilNext, 15000);
});
