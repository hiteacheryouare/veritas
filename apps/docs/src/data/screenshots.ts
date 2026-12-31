export type Appearance = "light" | "dark";

export type Shot = {
  name: string;
  screen: string;
  state: string;
  appearances: Appearance[];
  dialog?: boolean;
};

/*
 * Every screenshot the site uses. Files live in src/assets/screenshots as
 * `<name>-<appearance>.png`; a shot with no file yet renders nothing.
 * The screenshot pipeline regenerates these from the demo budget.
 */
export const screenshots: Shot[] = [
  { name: "onboarding-source", screen: "Setup, first question", state: "How do you want to start?, six tiles with New budget chosen, the sample preview with six empty envelopes, Continue", appearances: ["light"] },
  { name: "onboarding-lesson", screen: "Setup, budgeting lesson", state: "The first payday with Give every envelope a share chosen and what it did, the board all assigned with Rent 900.00, Groceries 200.00, Utilities 40.00, Car Repairs 60.00, Fun Money 80.00, Savings 120.00 and $1,400.00 in Checking", appearances: ["light"] },
  { name: "onboarding-envelopes", screen: "Setup, envelopes step", state: "The fourteen envelopes picked from the start, the preview listing them by group at To Budget $4,700.00", appearances: ["light"] },
  { name: "onboarding-assign", screen: "Setup, assign step", state: "A field for each of the fourteen envelopes, Rent 1,650.00, Groceries 400.00 and Fuel and Transit 150.00 typed in, To Budget $2,500.00, Put the Rest in Savings offered", appearances: ["light"] },
  { name: "window", screen: "Main window", state: "Budget screen for December 2026 in Our Budget, the sidebar showing all nine sections in their original order (Budget, Wallet, Accounts, Bills, Automations, Goals, Reports, Forecast, Magic Money), the accounts with balances, and Checking pinned", appearances: ["light", "dark"] },
  { name: "budget", screen: "Budget", state: "December 2026, To Budget 410.00 with Available funds and Budgeted, two goal cards, the Home group then Everyday, one envelope overspent (Dining Out) and two low (Electric, Household)", appearances: ["light", "dark"] },
  { name: "budget-months", screen: "Budget, several months", state: "3 Months on the synthetic sample budget: November, December (this month, focused) and January, Spent column on", appearances: ["light", "dark"] },
  { name: "cover-overspending", screen: "Budget, Cover popover", state: "Beside Dining Out's −72.26: Cover 72.26 overspent, To Budget chosen, Split… and Cover", appearances: ["light"] },
  { name: "close-envelope", screen: "Budget, Close dialog", state: "An envelope with money left: Left over, two rows under Where it goes with To Budget reading the rest and one envelope with a typed amount, each with its before and after line, Close Envelope enabled", appearances: ["light"] },
  { name: "wallet", screen: "Wallet", state: "Summary with Left on gift cards 75.00, On transit cards 23.60 and Owed on credit cards 1,784.25; gift cards Paper Lantern Books and Velvet Moth Cinema, Travel Card owing 58.40 and Credit Card owing 1,725.85, Everyday Debit in Checking, the Tram Card transit card; Used up lane collapsed with a count, holding Kettle Owl Cafe", appearances: ["light", "dark"] },
  { name: "accounts", screen: "Accounts", state: "On budget 72,933.97, Off budget 128,805.54 and Net worth 201,739.51; Needs you with the savings interest and Add All Interest; On budget and Off budget sections with each balance and Details open, so Cleared and Uncleared show; Closed folded with 2", appearances: ["light", "dark"] },
  { name: "register", screen: "Checking register", state: "Balance with the Everyday Debit card, Balance over time chart, filter row, cleared rows from Dec 14 back to Nov 30: moves to Savings and Brokerage with notes, the split car loan payment, Electric, Internet, the mortgage and two paychecks", appearances: ["light", "dark"] },
  { name: "move-money", screen: "Move money sheet", state: "200.00 from Checking to Savings with Now and After balances", appearances: ["light"], dialog: true },
  { name: "reconcile", screen: "Register, reconciling", state: "Checking with the Reconcile bar, statement balance 13,879.38, Cleared 13,879.38, Difference 0.00, Finish enabled", appearances: ["light"] },
  { name: "loan-details", screen: "Loan details sheet", state: "Car loan being paid: Paying it now? Yes, Payment 412.00, Balance includes unpaid interest off, Check the rate Once a year, More Options open with Interest builds, Last payment, Unpaid interest, Payment day, Lender", appearances: ["light", "dark"], dialog: true },
  { name: "savings-interest-waiting", screen: "Savings account page", state: "Six months waiting: Add All 6, three month rows with rate and dates, Skip, Edit… and Add on the first, a row for 3 more months of interest with its total and Show Them", appearances: ["light", "dark"] },
  { name: "bills", screen: "Bills, List", state: "List view on Dec 14; Left to pay by Dec 31 1,892.49, Paid in December 3,083.52, Still coming in by Dec 31 6,182.00; Needs you with Chimney Inspection 62.00 missed Dec 7 and Phone due today; Coming up with the other bills at their next dates; Paychecks; Paid and received in December (Mortgage, Internet, School Paycheck, Electric, Car Loan) and Paused (Gym) folded; every bill with an icon", appearances: ["light", "dark"] },
  { name: "bill-loan-pay", screen: "Bills, Mark Paid sheet for a loan bill", state: "Mark Mortgage paid: Paid on and Amount 2,447.24, How much is principal, and how much is interest? with Interest about 1,585.44 in Mortgage Interest, Escrow 512.00 in Tax & Insurance and Principal 349.80 in Loan Principal, and the unticked Budget checkbox for Loan Principal", appearances: ["light"], dialog: true },
  { name: "refinance-split", screen: "Accounts, Add transaction sheet", state: "A 6,000.00 Deposit to Checking from Closing agent, split: 10,000.00 from New Mortgage (← From New Mortgage) with Loan Principal in the envelope pop-up under it, and -4,000.00 in Interest and Fees", appearances: ["light"], dialog: true },
  { name: "bills-calendar", screen: "Bills, Calendar", state: "December 2026 by day: Chimney Inspection missed on the 7th, Mortgage, Internet, Electric and Car Loan paid on the 1st, 3rd, 8th and 12th, the School Paycheck received on the 4th, paychecks and scheduled transactions on their dates, today (Dec 14) selected with the Phone card and To pay 85.00 below", appearances: ["light", "dark"] },
  { name: "automations", screen: "Automations, Scheduled", state: "Needs you with Snow Removal, 90.00 missed Nov 27, and Post Today; Coming up with New Tires, 640.00 once on Dec 19, Weekly Savings, 500.00 Checking → Savings every week, both marked counts in Left to pay, and Tax Refund, 1,210.00 once on Mar 12, 2027; Paused (Cash Allowance) and Finished (Water Heater) folded", appearances: ["light", "dark"] },
  { name: "bill-editor", screen: "Bills, bill editor", state: "Internet: Type Bill, Pay Thistlewire Internet, From Checking, Envelope Internet, Exactly 70.00, We add it, 3rd and last day, More Date Options open with Ends after 24 times", appearances: ["light"], dialog: true },
  { name: "goals", screen: "Goals", state: "Japan Trip not on track, New Laptop on track for March, Winter Tires reached with Close Goal, Vet Bill in the Archive", appearances: ["light", "dark"] },
  { name: "goal-reached", screen: "Goals, a goal reaching its target", state: "New Laptop's target set to its balance, 1,350 of 1,350, ring closed with the check and Reached, beside Japan Trip at 64%", appearances: ["light"] },
  { name: "rule-editor", screen: "Rules, rule editor", state: "When imported payee contains MOSSBELL, then set payee to Mossbell Market and envelope to Groceries", appearances: ["light"], dialog: true },
  { name: "dashboard", screen: "Reports, Dashboard tab", state: "The five Veritas cards (Where your money went, Net profit, Debt paydown, Bills this month, Goal progress), then Total Income (YTD), Total Expenses (YTD), Avg Per Month, Avg Per Transaction, Net worth, Cash flow, This Month, Budget Overview, 3-Month Average, Transaction Calendar, Recent Net Worth Change and Dashboard Tips, with Your reports and All reports below", appearances: ["light", "dark"] },
  { name: "net-profit", screen: "Reports, Net profit", state: "June to November 2026, Income, Expenses, Net profit, Debt paydown, Savings and Net cash flow", appearances: ["light", "dark"] },
  { name: "sankey", screen: "Reports, Money flow", state: "November 2026, income on the left adding up to Total, flowing to groups, envelopes, Debt paydown, Savings and Unallocated", appearances: ["light", "dark"] },
  { name: "forecast", screen: "Forecast", state: "12-month horizon with its likely range, Compare at 12 months with As things are, and Goals in the Goals page's order: Japan Trip, New Laptop and Winter Tires", appearances: ["light", "dark"] },
  { name: "what-ifs", screen: "Forecast, comparing what-ifs", state: "12-month horizon, Compare at 12 months with As things are, Japan in September and Raise from February, each drawing its own line", appearances: ["light"] },
  { name: "statements", screen: "Reports, Statements", state: "Balance sheet of the synthetic sample budget, titled Our Budget, as of December 14, 2026", appearances: ["light", "dark"] },
  { name: "tax-pdf", screen: "Tax summary PDF", state: "Cover, the first page of the summary and the back page", appearances: ["light"] },
  { name: "wrapped-story", screen: "Reports, Wrapped story", state: "The biggest-month moment, playing full window", appearances: ["dark"] },
  { name: "wrapped-wall", screen: "Reports, Wrapped whole year", state: "That was 2026. with eight tiles, amounts hidden", appearances: ["dark"] },
  { name: "wrapped-pdf", screen: "Wrapped PDF export", state: "Cover, came in, the largest share and net worth pages of the annual report PDF", appearances: ["light"] },
  { name: "magic-money-consent", screen: "Magic Money, consent sheet", state: "Let an AI app read this budget? with the default choices, Everything It Can Read closed, What to share with payees shown, Exact amounts and All shared, Cancel and Allow Access", appearances: ["light"], dialog: true },
  { name: "magic-money-connect", screen: "Magic Money, Connect", state: "Access for AI apps on, the three setup steps with Copy Setup Prompt, Set It Up by Hand closed, No AI app has read this budget yet, What It Can See, with 1 thing hidden, closed", appearances: ["light"] },
  { name: "magic-money-suggestions", screen: "Magic Money, Suggestions", state: "The pasted reply Groceries and Home Repairs, Pasted, 5 seconds ago, with Dismiss All, and one shared card, 2 budget changes for December, both checked with their quoted reasons: Groceries Budgeted 560.00 to 600.00 and Available 303.07 to 343.07, Home Repairs Budgeted 150.00 to 100.00 and Available 1,500.00 to 1,450.00, To Budget in December 410.00 to 420.00, then Details, Dismiss 2 and Approve 2", appearances: ["light"] },
  { name: "import-actual", screen: "Setup, after importing from Actual", state: "The upgrade page after an import: What we can set up, We've selected the ones we're sure of., Goals with six unchecked envelopes that need a target, Debt and savings with Loan Principal and Investing unchecked and What each account is for 9 accounts, Paychecks and scheduled transactions with its icon row checked, Back, Skip and Set Up My Budget", appearances: ["light"] },
  { name: "import-ynab", screen: "Import from YNAB sheet", state: "What kind of account is each one?, Checking and Credit card chosen, Continue enabled", appearances: ["light"], dialog: true },
  { name: "import-bank-file", screen: "Import transactions sheet", state: "december.qif into Checking, Kettle Owl Cafe and Velvet Moth Cinema ticked as new, Ladlefern Food Bank linked to your entry, the Opening Balance not selected, Import 2 Transactions", appearances: ["light"], dialog: true },
  { name: "settings-accent", screen: "Settings, Appearance", state: "Match system selected in both, sixteen accents with Amethyst chosen, the App icon picker with Standard chosen", appearances: ["light", "dark"], dialog: true },
  { name: "palette", screen: "Go to Anything (⌘K)", state: "sav typed, Savings account with its balance highlighted", appearances: ["light"] },
];

export function shotFor(name: string): Shot {
  const shot = screenshots.find((s) => s.name === name);
  if (!shot) throw new Error(`Screenshot "${name}" isn't in src/data/screenshots.ts`);
  return shot;
}
