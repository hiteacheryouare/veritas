import { withBase } from './url.ts';

export const repo = 'https://github.com/hiteacheryouare/veritas';

export const siteLinks = [
	{ id: 'guide', label: 'Guide', href: withBase('/guide/') },
	{ id: 'learn', label: 'Learn', href: withBase('/learn/') },
	{ id: 'about', label: 'About', href: withBase('/about/') },
] as const;

export const downloadLink = { id: 'download', label: 'Download', href: withBase('/download/') } as const;

export const legalLinks = [
	{ id: 'privacy', label: 'Privacy', href: withBase('/privacy/') },
	{ id: 'disclaimers', label: 'Disclaimers', href: withBase('/disclaimers/') },
	{ id: 'licenses', label: 'Licenses', href: withBase('/licenses/') },
	{ id: 'credits', label: 'Credits', href: withBase('/credits/') },
] as const;

export const githubLinks = [
	{ label: 'Source code', href: repo },
	{ label: 'Report a problem', href: `${repo}/issues/new` },
	{ label: 'Report a security issue', href: `${repo}/security/policy` },
] as const;

export type LegalPage = typeof legalLinks[number]['id'];
export type PageId = typeof siteLinks[number]['id'] | LegalPage | 'download';
