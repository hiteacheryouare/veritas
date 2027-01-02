import type { APIRoute } from 'astro';
import bootstrap from '../../node_modules/bootstrap/LICENSE?raw';
import bootstrapIcons from '../../node_modules/bootstrap-icons/LICENSE?raw';
import floatingUi from '../../node_modules/@floating-ui/dom/LICENSE?raw';
import pagefind from '../../node_modules/pagefind/LICENSE/LICENSE?raw';
import calendar from '../../node_modules/vanilla-calendar-pro/LICENSE?raw';

const notices = {
	Bootstrap: bootstrap,
	'Bootstrap Icons': bootstrapIcons,
	'Floating UI': floatingUi,
	Pagefind: pagefind,
	'Vanilla Calendar Pro': calendar,
};

export const GET: APIRoute = () => {
	const body = Object.entries(notices)
		.map(([name, text]) => `${name}\n${'='.repeat(name.length)}\n\n${text.trim()}\n`)
		.join('\n\n');
	return new Response(body, { headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
};
