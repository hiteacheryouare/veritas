export interface Household { firstCents: number; secondCents: number; sharedCents: number }

export const split = ({ firstCents, secondCents, sharedCents }: Household) => {
	const earned = firstCents + secondCents;
	const firstShare = earned === 0 ? Math.round(sharedCents / 2) : Math.round((sharedCents * firstCents) / earned);
	const evenFirst = Math.ceil(sharedCents / 2);
	return {
		even: { first: evenFirst, second: sharedCents - evenFirst },
		proportional: { first: firstShare, second: sharedCents - firstShare },
		firstPercent: earned === 0 ? 50 : (firstCents / earned) * 100,
	};
};

export const couple: Household = { firstCents: 520_000, secondCents: 340_000, sharedCents: 360_000 };
