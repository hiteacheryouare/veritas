import { getCollection, type CollectionEntry } from "astro:content";
import { guideGroupIds, guideGroups, type GuideGroup, type SectionId } from "./sections.ts";
import { withBase } from "./url.ts";

export type Doc = CollectionEntry<"docs">;

export const slugOf = (doc: Doc) => doc.id.replace(/^[^/]+\//, "");
export const hrefOf = (doc: Doc) => withBase(`/${doc.data.section}/${slugOf(doc)}/`);

const groupRank = (doc: Doc) => (doc.data.group ? guideGroupIds.indexOf(doc.data.group) : 0);

export async function docsIn(section: SectionId) {
  const docs = await getCollection("docs", (d) => d.data.section === section);
  return docs.sort(
    (a, b) => groupRank(a) - groupRank(b) || a.data.order - b.data.order || a.data.title.localeCompare(b.data.title),
  );
}

export async function guideByGroup() {
  const docs = await docsIn("guide");
  return guideGroupIds
    .map((id: GuideGroup) => ({ id, title: guideGroups[id], docs: docs.filter((d) => d.data.group === id) }))
    .filter((g) => g.docs.length > 0);
}

export async function docByRef(ref: string) {
  const all = await getCollection("docs");
  const doc = all.find((d) => d.id === ref || d.id === `${ref}.mdx` || d.id.replace(/\.mdx$/, "") === ref);
  if (!doc) throw new Error(`No article "${ref}"`);
  return doc;
}
