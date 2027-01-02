export const sections = {
	guide: { title: 'Guide', description: 'Step-by-step help with every part of Veritas, from setting up a budget to exporting it.' },
	learn: { title: 'Learn', description: 'Articles about budgeting, saving, loans and credit that anyone can read.' },
} as const;

export type SectionId = keyof typeof sections;
export const sectionIds = Object.keys(sections) as [SectionId, ...SectionId[]];

export const guideGroups = {
	start: 'Start here',
	bring: 'Bring your money over',
	budget: 'Budgeting',
	accounts: 'Accounts and transactions',
	plan: 'Bills, paychecks and automations',
	loans: 'Homes, cars and loans',
	reports: 'Reports and looking ahead',
	magic: 'Magic Money',
	file: 'Your budget file',
	help: 'Settings and help',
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
