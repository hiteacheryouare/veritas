import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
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
