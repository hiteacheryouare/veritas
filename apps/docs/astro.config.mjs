import { fileURLToPath } from 'node:url';
import mdx from '@astrojs/mdx';
import { defineConfig, fontProviders } from 'astro/config';
import { bootstrapPrefix } from './build/bootstrapPrefix.ts';

const projectRoot = fileURLToPath(new URL('.', import.meta.url));
const brand = fileURLToPath(new URL('../../design/brand', import.meta.url));
const base = '/veritas';

export default defineConfig({
	site: 'https://hiteacheryouare.github.io',
	base,
	integrations: [mdx()],
	trailingSlash: 'always',
	redirects: {
		'/faq/': `${base}/guide/`,
		'/guide/rules/': `${base}/guide/automations/#rules`,
	},
	fonts: [
		{
			provider: fontProviders.local(),
			name: 'Hanken Grotesk',
			cssVariable: '--font-hanken',
			fallbacks: ['system-ui', 'sans-serif'],
			options: {
				variants: [
					{ src: ['./src/assets/fonts/hanken-grotesk-latin-variable.woff2'], weight: '400 900', style: 'normal' },
				],
			},
		},
	],
	vite: {
		server: { fs: { allow: [projectRoot, brand] } },
		css: { postcss: { plugins: [bootstrapPrefix] } },
	},
});
