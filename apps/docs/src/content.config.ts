import { defineCollection } from "astro:content";
import { glob } from "astro/loaders";
import { z } from "astro/zod";
import { sectionIds } from "./lib/sections.ts";

const source = z.object({
  id: z.string().regex(/^[a-z0-9-]+$/),
  title: z.string(),
  publisher: z.string(),
  url: z.url(),
  date: z.string(),
  note: z.string().optional(),
});

const docs = defineCollection({
  loader: glob({ pattern: "**/*.mdx", base: "./src/content/docs" }),
  schema: z
    .object({
      title: z.string(),
      description: z.string().max(160),
      section: z.enum(sectionIds),
      order: z.number().int(),
      updated: z.coerce.date(),
      sources: z.array(source).default([]),
    })
    .refine((d) => new Set(d.sources.map((s) => s.id)).size === d.sources.length, "Source ids must be unique"),
});

export const collections = { docs };

export type Source = z.infer<typeof source>;
