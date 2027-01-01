import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { z } from 'astro/zod';
import { guideGroupIds, sectionIds } from './lib/sections.ts';

const source = z.object({
	id: z.string().regex(/^[a-z0-9-]+$/),
	title: z.string(),
	publisher: z.string(),
	url: z.url(),
	date: z.string(),
	note: z.string().optional(),
});

const question = z.object({ q: z.string(), a: z.string() });

const docs = defineCollection({
	loader: glob({ pattern: '**/*.mdx', base: './src/content/docs' }),
	schema: ({ image }) => z
		.object({
			title: z.string(),
			description: z.string().max(160),
			section: z.enum(sectionIds),
			group: z.enum(guideGroupIds).optional(),
			order: z.number().int(),
			updated: z.coerce.date(),
			hero: z.object({ src: image(), alt: z.string() }).optional(),
			usOnly: z.boolean().default(false),
			sources: z.array(source).default([]),
			faq: z.array(question).default([]),
			related: z.array(z.string().regex(/^(guide|learn)\/[a-z0-9-]+$/)).default([]),
		})
		.refine((doc) => new Set(doc.sources.map(({ id }) => id)).size === doc.sources.length, 'Source ids must be unique')
		.refine((doc) => doc.section !== 'guide' || doc.group !== undefined, 'Guide articles need a group'),
});

export const collections = { docs };

export type Source = z.infer<typeof source>;
export type Question = z.infer<typeof question>;
