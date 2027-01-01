export const sections = {
	guide: { title: 'Guide', description: 'How to use Veritas, from the first launch to the year-end report.' },
	learn: { title: 'Learn', description: 'Articles on budgeting and personal finance, written for anyone.' },
} as const;

export type SectionId = keyof typeof sections;
export const sectionIds = Object.keys(sections) as [SectionId, ...SectionId[]];

export const guideGroups = {
	start: 'Start here',
	budget: 'Budget',
	accounts: 'Accounts',
	plan: 'Bills, goals and automations',
	reports: 'Reports and forecasts',
	magic: 'Magic Money',
	data: 'Bring data in and out',
	keep: 'Settings and safety',
	help: 'Help',
} as const;

export type GuideGroup = keyof typeof guideGroups;
export const guideGroupIds = Object.keys(guideGroups) as [GuideGroup, ...GuideGroup[]];

export const learnGroups = {
	budget: 'Budgeting',
	pay: 'Pay and taxes',
	credit: 'Credit and debt',
	save: 'Saving and investing',
	protect: 'Protecting your money',
} as const;

export type LearnGroup = keyof typeof learnGroups;
export const learnGroupIds = Object.keys(learnGroups) as [LearnGroup, ...LearnGroup[]];
