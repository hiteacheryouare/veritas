import type { APIRoute } from 'astro';
import bootstrap from '../../node_modules/bootstrap/LICENSE?raw';
import bootstrapIcons from '../../node_modules/bootstrap-icons/LICENSE?raw';
import pagefind from '../../node_modules/pagefind/LICENSE/LICENSE?raw';
import appNotices from '../../../../THIRD_PARTY_NOTICES.md?raw';

const typeface = appNotices.replaceAll('\r\n', '\n').split(/^## /m).find((section) => section.startsWith('Hanken Grotesk\n'));
if (!typeface) throw new Error('THIRD_PARTY_NOTICES.md has no Hanken Grotesk section');

const notices = {
	Bootstrap: bootstrap,
	'Bootstrap Icons': bootstrapIcons,
	Pagefind: pagefind,
	'Hanken Grotesk': typeface.replace('Hanken Grotesk\n', '').replaceAll('```', ''),
};

export const GET: APIRoute = () => {
	const body = Object.entries(notices)
		.map(([name, text]) => `${name}\n${'='.repeat(name.length)}\n\n${text.trim()}\n`)
		.join('\n\n');
	return new Response(body, { headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
};
