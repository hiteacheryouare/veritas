export const sections = {
  learn: { title: "Learn", description: "Articles on budgeting and personal finance, written for anyone.", inTopNav: true },
  guide: { title: "Guide", description: "How to use Veritas.", inTopNav: false },
} as const;

export type SectionId = keyof typeof sections;
export const sectionIds = Object.keys(sections) as [SectionId, ...SectionId[]];
