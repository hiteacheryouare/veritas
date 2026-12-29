import type { APIRoute } from "astro";
import { getCollection } from "astro:content";
import { hrefOf } from "../lib/docs.ts";
import { sectionIds } from "../lib/sections.ts";
import { withBase } from "../lib/url.ts";

const pages = Object.keys(import.meta.glob("./*.astro"))
  .map((file) => file.slice(2, -".astro".length))
  .filter((name) => name !== "404")
  .map((name) => withBase(name === "index" ? "/" : `/${name}/`));

export const GET: APIRoute = async ({ site }) => {
  if (!site) throw new Error("The sitemap needs `site` in astro.config");
  const docs = await getCollection("docs");
  const entries = [
    ...pages.map((path) => ({ path })),
    ...sectionIds.map((section) => ({ path: withBase(`/${section}/`) })),
    ...docs.map((doc) => ({ path: hrefOf(doc), lastmod: doc.data.updated.toISOString().slice(0, 10) })),
  ];
  const urls = entries
    .map(({ path, lastmod }: { path: string; lastmod?: string }) =>
      `  <url><loc>${new URL(path, site).href}</loc>${lastmod ? `<lastmod>${lastmod}</lastmod>` : ""}</url>`,
    )
    .join("\n");
  const body = `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls}\n</urlset>\n`;
  return new Response(body, { headers: { "Content-Type": "application/xml" } });
};
