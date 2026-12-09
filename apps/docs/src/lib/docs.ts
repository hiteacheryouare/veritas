import { getCollection, type CollectionEntry } from "astro:content";
import type { SectionId } from "./sections.ts";
import { withBase } from "./url.ts";

export type Doc = CollectionEntry<"docs">;

export const slugOf = (doc: Doc) => doc.id.replace(/^[^/]+\//, "");
export const hrefOf = (doc: Doc) => withBase(`/${doc.data.section}/${slugOf(doc)}/`);

export async function docsIn(section: SectionId) {
  const docs = await getCollection("docs", (d) => d.data.section === section);
  return docs.sort((a, b) => a.data.order - b.data.order || a.data.title.localeCompare(b.data.title));
}
