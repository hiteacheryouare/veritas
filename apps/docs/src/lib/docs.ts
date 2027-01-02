import { getCollection, type CollectionEntry } from 'astro:content';
import { guideGroupIds, guideGroups, learnGroupIds, learnGroups, type LearnGroup, type SectionId } from './sections.ts';
import { withBase } from './url.ts';

export type Doc = CollectionEntry<'docs'>;

export const slugOf = (doc: Doc) => doc.id.replace(/^[^/]+\//, '');
export const hrefOf = (doc: Doc) => withBase(`/${doc.data.section}/${slugOf(doc)}/`);

const groupIds: readonly string[] = [...guideGroupIds, ...learnGroupIds];
const groupRank = (doc: Doc) => (doc.data.group ? groupIds.indexOf(doc.data.group) : groupIds.length);

export const docsIn = async (section: SectionId) => {
	const docs = await getCollection('docs', (doc) => doc.id.startsWith(`${section}/`));
	const stray = docs.find((doc) => doc.data.section !== section);
	if (stray) throw new Error(`${stray.id} says section "${stray.data.section}" but lives in "${section}/"`);
	return docs.toSorted(
		(a, b) => groupRank(a) - groupRank(b) || a.data.order - b.data.order || a.data.title.localeCompare(b.data.title),
	);
};

export const guideByGroup = async () => {
	const docs = await docsIn('guide');
	return guideGroupIds
		.map((id) => ({ id, title: guideGroups[id], docs: docs.filter((doc) => doc.data.group === id) }))
		.filter((group) => group.docs.length > 0);
};

export const docByRef = async (ref: string) => {
	const all = await getCollection('docs');
	const doc = all.find(({ id }) => id.replace(/\.mdx$/, '') === ref);
	if (!doc) throw new Error(`No article "${ref}"`);
	return doc;
};

export const learnByGroup = async () => {
	const docs = await docsIn('learn');
	const grouped = learnGroupIds.map((id) => ({ id, title: learnGroups[id] as string, docs: docs.filter((doc) => doc.data.group === id) }));
	const loose = docs.filter((doc) => !learnGroupIds.includes(doc.data.group as LearnGroup));
	return [...grouped, { id: 'more', title: 'More articles', docs: loose }].filter((group) => group.docs.length > 0);
};

const linkTo = (doc?: Doc) => doc && { href: hrefOf(doc), title: doc.data.title };

export const articlePaths = async (section: SectionId) => {
	const docs = await docsIn(section);
	return docs.map((doc, index) => ({
		params: { slug: slugOf(doc) },
		props: { doc, prev: linkTo(docs[index - 1]), next: linkTo(docs[index + 1]) },
	}));
};
