import assert from "node:assert/strict";
import { test } from "node:test";
import { parseCents, percentTenths } from "./cents.ts";

test("parses what people type into money fields", () => {
  assert.equal(parseCents("2,400"), 240000);
  assert.equal(parseCents("$1,234.5"), 123450);
  assert.equal(parseCents(" 0.07 "), 7);
  assert.equal(parseCents(""), 0);
  assert.equal(parseCents("12.345"), 1235);
  assert.equal(parseCents("12.344"), 1234);
  assert.equal(parseCents("-40"), 4000);
  assert.equal(parseCents("abc"), null);
  assert.equal(parseCents("."), null);
  assert.equal(parseCents("1.2.3"), null);
});

test("rounds percentages half up to a tenth", () => {
  assert.equal(percentTenths(260000, 400000), 650);
  assert.equal(percentTenths(86000, 400000), 215);
  assert.equal(percentTenths(1, 2000), 1);
});
