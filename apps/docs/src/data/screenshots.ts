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
  { name: "onboarding-source", screen: "Setup, first question", state: "Where your budget is coming from, with Actual Budget, YNAB, Bank file and Starting fresh, nothing chosen yet", appearances: ["light"] },
  { name: "onboarding-lesson", screen: "Setup, budgeting lesson", state: "The lesson's $2,400 paycheck part-way through, Rent and Groceries filled", appearances: ["light"] },
  { name: "onboarding-paycheck", screen: "Setup, take-home pay", state: "2,400.00 every two weeks, Pick the date on, the read-back of the first due date, the preview showing Paycheck as expected", appearances: ["light"] },
  { name: "onboarding-accounts", screen: "Setup, accounts step", state: "Checking and Savings on with balances typed, Credit card and Cash off", appearances: ["light"] },
  { name: "onboarding-envelopes", screen: "Setup, envelopes step", state: "The starter set with the 14 pre-picked envelopes ticked", appearances: ["light"] },
  { name: "onboarding-assign", screen: "Setup, assign step", state: "This month's money part-placed, with Put the rest in Savings offered", appearances: ["light"] },
  { name: "window", screen: "Main window", state: "Budget screen with the sidebar showing every section and one pinned account", appearances: ["light", "dark"] },
  { name: "budget", screen: "Budget", state: "Mid-month, Everyday group first, one envelope overspent (Dining out) and one low, two goal cards beside To Budget", appearances: ["light", "dark"] },
  { name: "budget-months", screen: "Budget, several months", state: "3 Months: November, December (this month, focused) and January, Spent column on", appearances: ["light", "dark"] },
  { name: "budget-editing", screen: "Budget, editing an amount", state: "Groceries Budgeted field holding 400+52, preview Return sets 452.00", appearances: ["light"] },
  { name: "to-budget-popover", screen: "Budget, To Budget popover", state: "Assign to Underfunded with 3 envelopes, Fund Goals for This Month with 2 goals, Hold for Next Month", appearances: ["light"] },
  { name: "move-budget", screen: "Budget, Move budget sheet", state: "From Dining Out to Groceries, 40.00", appearances: ["light"] },
  { name: "cover-overspending", screen: "Budget, Cover popover", state: "Dining Out overspent by 23.50, From set to To Budget", appearances: ["light"] },
  { name: "envelope-menu", screen: "Budget, envelope context menu", state: "Right-click on Groceries showing the full menu", appearances: ["light"] },
  { name: "accounts", screen: "Accounts", state: "On budget and Off budget sections with Cleared, Uncleared and Balance, one asset showing Last updated", appearances: ["light", "dark"] },
  { name: "new-account", screen: "Accounts, New account sheet", state: "Kind set to Credit card, Owed today filled", appearances: ["light"] },
  { name: "add-transaction", screen: "Add transaction sheet", state: "Fresh Market, 96.40 Payment, Groceries, Checking, today, a #tag in notes", appearances: ["light"] },
  { name: "register", screen: "Checking register", state: "Balance-by-day chart, filter row, reconciled, cleared and uncleared rows, a transfer and a split", appearances: ["light", "dark"] },
  { name: "move-money", screen: "Move money sheet", state: "400.00 from Checking to Savings with Now and After balances", appearances: ["light"] },
  { name: "loan-payment", screen: "Move money sheet, loan payment", state: "Checking to Car loan, interest typed, principal worked out, rate estimate line", appearances: ["light"] },
  { name: "reconcile", screen: "Register, reconciling", state: "Reconcile bar with a statement balance, Cleared and Difference 0.00, Finish enabled", appearances: ["light"] },
  { name: "loan-details", screen: "Loan Details sheet", state: "Car loan with rate, payment, payment day and lender", appearances: ["light"] },
  { name: "update-value", screen: "Update value sheet", state: "House with a new value and the change-in-value lines", appearances: ["light"] },
  { name: "bills", screen: "Bills", state: "Upcoming with two bills this week, All bills list with rent, phone and electric", appearances: ["light", "dark"] },
  { name: "bill-editor", screen: "Bills, New bill sheet", state: "Electric, About 90.00, monthly on the 15th, Confirm first", appearances: ["light"] },
  { name: "goals", screen: "Goals", state: "Three goal cards with rings: on track, behind, reached; one closed goal in the Archive", appearances: ["light", "dark"] },
  { name: "goal-reached", screen: "Goals, a goal reaching its target", state: "Emergency Fund's ring closing with the check, mid-burst", appearances: ["light"] },
  { name: "rule-editor", screen: "Rules, rule editor", state: "When imported payee contains AMZN, then set payee to Amazon and envelope to Shopping", appearances: ["light"] },
  { name: "rule-apply", screen: "Rules, Apply to existing", state: "14 matching transactions with checkboxes and their changes", appearances: ["light"] },
  { name: "dashboard", screen: "Reports, dashboard", state: "A full dashboard of cards: Net worth, Cash flow, Calendar, Age of money and others", appearances: ["light", "dark"] },
  { name: "net-profit", screen: "Reports, Net Profit", state: "6 months, Expenses expanded by group, Debt paydown, Savings and Net cash flow below", appearances: ["light", "dark"] },
  { name: "sankey", screen: "Reports, Sankey", state: "Last full month, income on the left flowing to groups, envelopes, Debt paydown, Savings and Unallocated", appearances: ["light", "dark"] },
  { name: "custom-report", screen: "Reports, Custom reports", state: "Spending by envelope, bar chart and table, Last 6 months", appearances: ["light", "dark"] },
  { name: "forecast", screen: "Insights, Forecast", state: "12-month horizon with its likely range, past months and the shaded projection", appearances: ["light", "dark"] },
  { name: "what-ifs", screen: "Insights, Forecast comparing what-ifs", state: "Baseline plus New car and Raise in March, Compare at 12 months", appearances: ["light"] },
  { name: "tax-setup", screen: "Tax, Choose Envelopes and Tags dialog", state: "Health in Medical, Gifts in Charitable giving, #medical mapped to Medical, one archived envelope", appearances: ["light"] },
  { name: "statements", screen: "Insights, Statements", state: "Balance sheet as of the last month end", appearances: ["light"] },
  { name: "tax-pdf", screen: "Tax summary PDF", state: "Cover, the first page of the summary and the back page", appearances: ["light"] },
  { name: "wrapped-story", screen: "Insights, Wrapped story", state: "The biggest-month moment, playing full window", appearances: ["dark"] },
  { name: "wrapped-wall", screen: "Insights, Wrapped whole year", state: "That was 2026. with six tiles, amounts hidden", appearances: ["dark"] },
  { name: "wrapped-pdf", screen: "Wrapped PDF export", state: "Cover, contents, the ledger and a back page of the annual report PDF", appearances: ["light"] },
  { name: "magic-money-ask", screen: "Magic Money, Ask", state: "Mo Nee on, \"Which envelopes ran over budget lately?\" asked and answered with two envelopes", appearances: ["light", "dark"] },
  { name: "magic-money-connect", screen: "Magic Money, Connect", state: "Access for AI apps on, the MCP setup to copy, snapshot choices with notes hidden and 3 months, last read time", appearances: ["light"] },
  { name: "magic-money-suggestions", screen: "Magic Money, Suggestions", state: "Two cards waiting: Move budget 40.00 from Dining Out to Groceries, and Create rule for AMZN", appearances: ["light"] },
  { name: "import-actual", screen: "Setup, after importing from Actual", state: "Counts of accounts, envelopes and bills found, That looks right", appearances: ["light"] },
  { name: "import-ynab", screen: "Import from YNAB sheet", state: "What kind of account is each one, types chosen, Accept Suggested", appearances: ["light"] },
  { name: "import-bank-file", screen: "Import transactions sheet", state: "New rows ticked, one row matched to a typed transaction, Import 23 transactions", appearances: ["light"] },
  { name: "settings", screen: "Settings, Celebrations & nudges", state: "Confetti on, bill reminders 3 days, Explanations and hints on Some experience", appearances: ["light"] },
  { name: "settings-accent", screen: "Settings, Appearance", state: "System selected, the accent picker with Amethyst chosen and the pointer over Cobalt", appearances: ["light", "dark"] },
  { name: "sidebar-settings", screen: "Settings, Sidebar", state: "The seven sections ticked, each with up and down arrows, Start on Budget", appearances: ["light"] },
  { name: "settings-backups", screen: "Settings, Backups", state: "Folder, Daily schedule, last backup time, the snapshot list", appearances: ["light"] },
  { name: "palette", screen: "Go to Anything (⌘K)", state: "sav typed, Savings account with its balance highlighted", appearances: ["light"] },
];

export function shotFor(name: string): Shot {
  const shot = screenshots.find((s) => s.name === name);
  if (!shot) throw new Error(`Screenshot "${name}" isn't in src/data/screenshots.ts`);
  return shot;
}
