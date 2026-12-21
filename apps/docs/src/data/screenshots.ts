export type Appearance = "light" | "dark";

export type Shot = {
  name: string;
  screen: string;
  state: string;
  appearances: Appearance[];
};

/*
 * Every screenshot the site uses. Files live in src/assets/screenshots as
 * `<name>-<appearance>.png`; a shot with no file yet renders nothing.
 * The screenshot pipeline regenerates these from the demo budget.
 */
export const screenshots: Shot[] = [
  { name: "welcome", screen: "Empty window, no budget open", state: "The indigo welcome with New budget… and Import from Actual…", appearances: ["light"] },
  { name: "tour", screen: "Budget, first-run tour", state: "Tour step 2 of 5 pointing at a Budgeted amount being edited", appearances: ["light"] },
  { name: "budget", screen: "Budget", state: "Mid-month, Everyday group first, one envelope overspent (Dining out) and one low, two goal cards beside To Budget", appearances: ["light", "dark"] },
  { name: "dashboard", screen: "Reports, dashboard", state: "A full dashboard of cards: Net worth, Cash flow, Calendar, Age of money and others", appearances: ["light", "dark"] },
  { name: "sankey", screen: "Reports, Sankey", state: "Last full month, income on the left flowing to groups, envelopes, Debt paydown, Savings and Unallocated", appearances: ["light", "dark"] },
  { name: "custom-report", screen: "Reports, Custom reports", state: "Spending by category, bar chart and table, Last 6 months", appearances: ["light", "dark"] },
  { name: "wrapped-story", screen: "Insights, Wrapped story", state: "The biggest-month card, playing full window", appearances: ["dark"] },
  { name: "wrapped-pdf", screen: "Wrapped PDF export", state: "Cover, contents, the ledger and a back page of the annual report PDF", appearances: ["light"] },
  { name: "tax-pdf", screen: "Tax summary PDF", state: "Cover, the first page of the summary and the back page", appearances: ["light"] },
];

export function shotFor(name: string): Shot {
  const shot = screenshots.find((s) => s.name === name);
  if (!shot) throw new Error(`Screenshot "${name}" isn't in src/data/screenshots.ts`);
  return shot;
}
