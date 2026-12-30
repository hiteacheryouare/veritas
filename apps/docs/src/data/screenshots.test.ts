import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { screenshots } from "./screenshots.ts";

const docs = new URL("../content/docs/", import.meta.url);
const assets = new URL("../assets/screenshots/", import.meta.url);
const names = new Set(screenshots.map((shot) => shot.name));

const articles = readdirSync(docs, { recursive: true, encoding: "utf8" })
  .filter((file) => file.endsWith(".mdx"))
  .map((file) => ({ file, text: readFileSync(new URL(file, docs), "utf8") }));

test("every screenshot is listed once", () => {
  assert.equal(names.size, screenshots.length);
});

for (const { file, text } of articles) {
  test(`${file} only uses screenshots from the manifest`, () => {
    const used = [...text.matchAll(/<Screenshot name="([^"]+)"/g)].map((m) => m[1]);
    assert.deepEqual(used.filter((name) => !names.has(name)), []);
  });
}

const awaitingFiles = new Set([
  "automations-dark",
  "automations-light",
  "bill-editor-split-light",
  "bill-loan-pay-light",
  "bill-pay-part-light",
  "bills-calendar-dark",
  "bills-calendar-light",
  "card-gallery-light",
  "close-envelope-light",
  "home-card-editor-light",
  "import-bill-offer-light",
  "import-interest-dark",
  "import-interest-light",
  "loan-details-dark",
  "loan-not-paying-dark",
  "loan-not-paying-light",
  "loan-pay-extra-light",
  "loan-payment-dark",
  "loan-rate-popover-dark",
  "loan-rate-popover-light",
  "loan-whole-payment-dark",
  "loan-whole-payment-light",
  "magic-money-consent-light",
  "magic-money-snapshot-light",
  "move-money-incoming-light",
  "refinance-split-light",
  "register-graph-dark",
  "register-graph-light",
  "sale-split-light",
  "savings-interest-setup-dark",
  "savings-interest-setup-light",
  "savings-interest-waiting-dark",
  "savings-interest-waiting-light",
  "wallet-add-card-light",
  "wallet-dark",
  "wallet-light",
]);

const components = readdirSync(new URL("../", import.meta.url), { recursive: true, encoding: "utf8" })
  .filter((file) => file.endsWith(".astro"))
  .map((file) => readFileSync(new URL(`../${file}`, import.meta.url), "utf8"));
const used = new Set(
  [...articles.map(({ text }) => text), ...components].flatMap((text) =>
    [...text.matchAll(/<(?:Screenshot|Shot)\b[^>]*?\bname="([^"]+)"/g)].map((m) => m[1]),
  ),
);
const missingFiles = screenshots
  .filter((shot) => used.has(shot.name))
  .flatMap((shot) => shot.appearances.map((a) => `${shot.name}-${a}`))
  .filter((file) => !existsSync(new URL(`${file}.png`, assets)));

test("every screenshot a page uses has a file for each appearance", () => {
  assert.deepEqual(missingFiles.filter((file) => !awaitingFiles.has(file)), []);
});

test("shots awaiting files are still missing one", () => {
  assert.deepEqual([...awaitingFiles].filter((file) => !missingFiles.includes(file)), []);
});

test("every screenshot file belongs to a listed shot and appearance", () => {
  const files = readdirSync(assets).filter((file) => file.endsWith(".png"));
  const expected = new Set(screenshots.flatMap((shot) => shot.appearances.map((a) => `${shot.name}-${a}.png`)));
  assert.deepEqual(files.filter((file) => !expected.has(file)), []);
});

test("guide links point at articles that exist", () => {
  const slugs = new Set(articles.map(({ file }) => file.replace(/\.mdx$/, "")));
  const pages = new Set(["download", "privacy"]);
  const broken: string[] = [];
  for (const { file, text } of articles) {
    const [section] = file.split("/");
    for (const [, target] of text.matchAll(/\]\((\.\.\/[^)#\s]*)/g)) {
      const parts = new URL(target, `https://site/${section}/article/`).pathname.split("/").filter(Boolean);
      const ref = parts.join("/");
      const ok = parts.length === 2 ? slugs.has(ref) : parts.length === 1 && (pages.has(ref) || ref === "guide" || ref === "learn");
      if (!ok) broken.push(`${file}: ${target}`);
    }
  }
  assert.deepEqual(broken, []);
});
