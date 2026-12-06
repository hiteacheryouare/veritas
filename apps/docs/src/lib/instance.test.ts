import assert from "node:assert/strict";
import { test } from "node:test";
import { instanceId } from "./instance.ts";

test("the first instance on a page keeps the plain prefix and later ones are numbered", () => {
  const page = {};
  assert.equal(instanceId(page, "alloc"), "alloc");
  assert.equal(instanceId(page, "alloc"), "alloc-2");
  assert.equal(instanceId(page, "compare"), "compare");
});

test("pages count separately", () => {
  assert.equal(instanceId({}, "alloc"), "alloc");
  assert.equal(instanceId({}, "alloc"), "alloc");
});
