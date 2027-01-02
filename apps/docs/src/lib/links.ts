import { withBase } from './url.ts';

export const repo = 'https://github.com/hiteacheryouare/veritas';

export const siteLinks = [
	{ id: 'guide', label: 'Guide', href: withBase('/guide/') },
	{ id: 'learn', label: 'Learn', href: withBase('/learn/') },
	{ id: 'about', label: 'About', href: withBase('/about/') },
] as const;

export const legalLinks = [
	{ id: 'privacy', label: 'Privacy', href: withBase('/privacy/') },
	{ id: 'licenses', label: 'Licenses and credits', href: withBase('/licenses/') },
] as const;

export type LegalPage = typeof legalLinks[number]['id'];
export type PageId = typeof siteLinks[number]['id'] | LegalPage | 'download' | 'faq';
