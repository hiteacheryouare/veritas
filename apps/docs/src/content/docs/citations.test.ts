import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("./", import.meta.url);
const files = readdirSync(root, { recursive: true, encoding: "utf8" }).filter((f) => f.endsWith(".mdx"));

for (const file of files) {
  test(`${file} numbers its sources in the order they are first cited`, () => {
    const text = readFileSync(new URL(file, root), "utf8");
    const [, frontmatter = "", body = ""] = /^---\n([\s\S]*?)\n---\n([\s\S]*)$/.exec(text.replace(/\r\n/g, "\n")) ?? [];
    const listed = [...frontmatter.matchAll(/^\s+- id: ([a-z0-9-]+)$/gm)].map((m) => m[1]);
    const cited: string[] = [];
    for (const m of body.matchAll(/<Cite id="([^"]+)"|cites=\{\[([^\]]*)\]\}/g)) {
      const ids = m[1] ? [m[1]] : [...m[2].matchAll(/"([^"]+)"/g)].map((x) => x[1]);
      for (const id of ids) if (!cited.includes(id)) cited.push(id);
    }
    assert.deepEqual(cited, listed);
  });
}
