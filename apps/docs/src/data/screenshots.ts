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
  { name: "onboarding-source", screen: "Setup, first question", state: "Are you bringing a budget from another app?, four tiles with Starting fresh chosen, Continue", appearances: ["light"] },
  { name: "onboarding-lesson", screen: "Setup, budgeting lesson", state: "The lesson's $2,400.00 paycheck before any of it is placed, above Rent, Groceries, Student loan, Fun Fund and Vacation", appearances: ["light"] },
  { name: "onboarding-paycheck", screen: "Setup, take-home pay", state: "2400.50 twice a month, Pick the date on at December 22, and the read-back of the first due date", appearances: ["light"] },
  { name: "onboarding-accounts", screen: "Setup, accounts step", state: "Checking 3,200.00 and Savings 1,500.00 ticked, Credit card and Cash unticked, the preview listing both", appearances: ["light"] },
  { name: "onboarding-envelopes", screen: "Setup, envelopes step", state: "The fourteen envelopes picked from the start, the preview listing them by group at To Budget $4,700.00", appearances: ["light"] },
  { name: "onboarding-assign", screen: "Setup, assign step", state: "A field for each of the fourteen envelopes, Rent 1,650.00, Groceries 400.00 and Fuel and Transit 150.00 typed in, To Budget $2,500.00, Put the Rest in Savings offered", appearances: ["light"] },
  { name: "window", screen: "Main window", state: "Budget screen for December 2026 in Our Budget, the sidebar showing every section with Forecast after Reports, the accounts with balances, and Checking pinned", appearances: ["light", "dark"] },
  { name: "budget", screen: "Budget", state: "Mid-month, Everyday group first, one envelope overspent (Dining out) and one low, two goal cards beside To Budget", appearances: ["light", "dark"] },
  { name: "budget-months", screen: "Budget, several months", state: "3 Months on the synthetic sample budget: September, October (this month, focused) and November, Spent column on", appearances: ["light", "dark"] },
  { name: "budget-editing", screen: "Budget, editing an amount", state: "Groceries Budgeted field holding 400+52, preview Return sets 452.00 beside it", appearances: ["light"] },
  { name: "to-budget-popover", screen: "Budget, To Budget popover", state: "Popover under the To Budget card: Assign to Underfunded with 1 envelope, $34.75, Fund Goals for This Month dimmed, Hold for Next Month, Move to an Envelope", appearances: ["light"] },
  { name: "move-budget", screen: "Budget, Move budget sheet", state: "From Groceries to To Budget, 93.38", appearances: ["light"] },
  { name: "cover-overspending", screen: "Budget, Cover popover", state: "Under Dining out's −34.75: Cover 34.75 overspent, To Budget chosen, Cover", appearances: ["light"] },
  { name: "envelope-menu", screen: "Budget, envelope context menu", state: "Right-click on Groceries showing the full menu", appearances: ["light"] },
  { name: "accounts", screen: "Accounts", state: "On budget, Off budget and Closed sections with Cleared, Uncleared and Balance", appearances: ["light", "dark"] },
  { name: "new-account", screen: "Accounts, New account sheet", state: "Type set to Credit card, Owed today filled", appearances: ["light"] },
  { name: "add-transaction", screen: "Add transaction sheet", state: "Lakeside Pharmacy, 23.00 Payment, Household, Checking, today, Allergy refill #medical in notes", appearances: ["light"] },
  { name: "register", screen: "Checking register", state: "Balance chart, filter row, cleared and uncleared rows, transfers, tagged notes and a car loan payment", appearances: ["light", "dark"] },
  { name: "move-money", screen: "Move money sheet", state: "200.00 from Checking to Savings with Now and After balances", appearances: ["light"] },
  { name: "loan-payment", screen: "Move money sheet, loan payment", state: "412.00 from Checking to Car loan, interest 80.20 typed, principal 331.80 worked out, rate estimate line", appearances: ["light"] },
  { name: "reconcile", screen: "Register, reconciling", state: "Checking with the Reconcile bar, statement balance 50,927.30, Cleared 50,927.30, Difference 0.00, Finish enabled", appearances: ["light"] },
  { name: "loan-details", screen: "Loan Details sheet", state: "Car loan with More Options open: 9.80% rate, 412.00 payment, payment day 12, Lakeshore Credit Union", appearances: ["light"] },
  { name: "update-value", screen: "Update value sheet", state: "Brokerage, new value 33,120.00, balance before 31,800.00, change +1,320.00, Details open", appearances: ["light"] },
  { name: "bills", screen: "Bills, List", state: "Left to pay by Nov 30 about 512.99, Paid in November 1,765.00, Still coming in 2,400.00 to 2,600.00; Needs you with the car loan missed and electric due today; Coming up, Paid in November, Paused with gym, Ended folded", appearances: ["light", "dark"] },
  { name: "bill-pay", screen: "Bills, Mark Paid popover", state: "Mark Car loan paid, Paid on today, Amount 412.00, Cancel and Mark Paid", appearances: ["light"] },
  { name: "bill-editor", screen: "Bills, bill editor", state: "Internet, Exactly 70.00, Auto-post, the 3rd and last day of each month, More Date Options open with Ends after 24 times", appearances: ["light"] },
  { name: "goals", screen: "Goals", state: "New laptop on track, Japan trip behind, Winter tires reached with Close Goal, Vet bill in the Archive", appearances: ["light", "dark"] },
  { name: "goal-reached", screen: "Goals, a goal reaching its target", state: "New laptop's target set to its balance, ring closed with the check and Reached", appearances: ["light"] },
  { name: "rule-editor", screen: "Rules, rule editor", state: "When imported payee contains AMZN, then set payee to Amazon and envelope to Household", appearances: ["light"] },
  { name: "rule-apply", screen: "Rules, Apply to existing transactions", state: "Three Amazon transactions, two ticked, one reconciled row flagged, Apply to 2", appearances: ["light"] },
  { name: "dashboard", screen: "Reports, dashboard", state: "A full dashboard of cards: Net worth, Cash flow, Calendar, Age of money and others", appearances: ["light", "dark"] },
  { name: "net-profit", screen: "Reports, Net Profit", state: "June to November 2026, Income, Expenses, Net Profit, Debt paydown, Savings and Net cash flow", appearances: ["light", "dark"] },
  { name: "sankey", screen: "Reports, Sankey", state: "Last full month, income on the left flowing to groups, envelopes, Debt paydown, Savings and Unallocated", appearances: ["light", "dark"] },
  { name: "custom-report", screen: "Reports, Custom reports", state: "Spending by envelope, bar chart and table, Last 6 months", appearances: ["light", "dark"] },
  { name: "forecast", screen: "Forecast", state: "12-month horizon with its likely range, Compare at 12 months and the Goals ETAs", appearances: ["light", "dark"] },
  { name: "what-ifs", screen: "Forecast, comparing what-ifs", state: "Baseline plus Japan in March and Raise from February, Compare at 6 months", appearances: ["light"] },
  { name: "tax-setup", screen: "Tax, Choose Envelopes and Tags dialog", state: "Gifts in Charitable giving, Paycheck in W-2 income, #medical mapped to Medical and #hsa to HSA contributions", appearances: ["light"] },
  { name: "statements", screen: "Reports, Statements", state: "Balance sheet of the synthetic sample budget, titled Our Budget, as of October 20, 2026", appearances: ["light", "dark"] },
  { name: "tax-pdf", screen: "Tax summary PDF", state: "Cover, the first page of the summary and the back page", appearances: ["light"] },
  { name: "wrapped-story", screen: "Reports, Wrapped story", state: "The biggest-month moment, playing full window", appearances: ["dark"] },
  { name: "wrapped-wall", screen: "Reports, Wrapped whole year", state: "That was 2026. with eight tiles, amounts hidden", appearances: ["dark"] },
  { name: "wrapped-pdf", screen: "Wrapped PDF export", state: "Cover, contents, the ledger and a back page of the annual report PDF", appearances: ["light"] },
  { name: "magic-money-ask", screen: "Magic Money, Mo Nee panel", state: "The Mo Nee panel with two questions answered, groceries last month and net worth", appearances: ["light", "dark"] },
  { name: "magic-money-connect", screen: "Magic Money, Connect", state: "Access for AI apps on, the MCP setup naming /Applications/Veritas.app, notes hidden and Last 3 months, no AI app has read it yet", appearances: ["light"] },
  { name: "magic-money-suggestions", screen: "Magic Money, Suggestions", state: "A pasted reply with two cards waiting: Set budget for Groceries and Move budget for Dining Out, each with Budgeted and Available before and after", appearances: ["light"] },
  { name: "import-actual", screen: "Setup, after importing from Actual", state: "Does this match your old budget?, 7 accounts, 9 envelopes and 6 bills, That Looks Right", appearances: ["light"] },
  { name: "import-ynab", screen: "Import from YNAB sheet", state: "What kind of account is each one?, Checking and Credit card chosen, Continue enabled", appearances: ["light"] },
  { name: "import-bank-file", screen: "Import transactions sheet", state: "january.qif into Checking, two new rows ticked, Fernwood Market linked to your entry, Import 2 Transactions", appearances: ["light"] },
  { name: "settings", screen: "Settings, Celebrations & nudges", state: "The three celebration switches and bill reminders on, Due in 3 days, Explanations and hints on Some experience", appearances: ["light"] },
  { name: "settings-accent", screen: "Settings, Appearance", state: "System selected in light and Dark in dark, sixteen accents with Amethyst chosen, the App icon picker with Standard chosen", appearances: ["light", "dark"] },
  { name: "sidebar-settings", screen: "Settings, Sidebar", state: "The seven sections ticked, each with up and down arrows, Start on Budget", appearances: ["light"] },
  { name: "settings-backups", screen: "Settings, Backups", state: "The stub's /stub/Backups folder, Daily schedule, Last backup Never, Back Up Now, and Budgets on this Mac listing Cabin and Archive, which can't be found", appearances: ["light"] },
  { name: "palette", screen: "Go to Anything (⌘K)", state: "sav typed, Savings account with its balance highlighted", appearances: ["light"] },
];

export function shotFor(name: string): Shot {
  const shot = screenshots.find((s) => s.name === name);
  if (!shot) throw new Error(`Screenshot "${name}" isn't in src/data/screenshots.ts`);
  return shot;
}
