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
  { name: "onboarding-source", screen: "Setup, first question", state: "How do you want to start?, six tiles with New budget chosen, the sample preview with six empty envelopes, Continue", appearances: ["light"] },
  { name: "onboarding-lesson", screen: "Setup, budgeting lesson", state: "The first payday with Give every envelope a share chosen and what it did, the board all assigned with Rent 900.00, Groceries 200.00, Utilities 40.00, Car Repairs 60.00, Fun Money 80.00, Savings 120.00 and $1,400.00 in Checking", appearances: ["light"] },
  { name: "onboarding-paycheck", screen: "Setup, take-home pay", state: "2400.50 twice a month, Pick the date on at December 22, and the read-back Your next paycheck is expected…", appearances: ["light"] },
  { name: "onboarding-accounts", screen: "Setup, accounts step", state: "Checking 3,200.00 and Savings 1,500.00 ticked, Credit card and Cash unticked, the preview listing both", appearances: ["light"] },
  { name: "onboarding-envelopes", screen: "Setup, envelopes step", state: "The fourteen envelopes picked from the start, the preview listing them by group at To Budget $4,700.00", appearances: ["light"] },
  { name: "onboarding-assign", screen: "Setup, assign step", state: "A field for each of the fourteen envelopes, Rent 1,650.00, Groceries 400.00 and Fuel and Transit 150.00 typed in, To Budget $2,500.00, Put the Rest in Savings offered", appearances: ["light"] },
  { name: "window", screen: "Main window", state: "Budget screen for December 2026 in Our Budget, the sidebar showing all nine sections in their original order (Budget, Wallet, Accounts, Bills, Automations, Goals, Reports, Forecast, Magic Money), the accounts with balances, and Checking pinned", appearances: ["light", "dark"] },
  { name: "budget", screen: "Budget", state: "Mid-month, Everyday group first, one envelope overspent (Dining out) and one low, two goal cards beside To Budget", appearances: ["light", "dark"] },
  { name: "budget-months", screen: "Budget, several months", state: "3 Months on the synthetic sample budget: September, October (this month, focused) and November, Spent column on", appearances: ["light", "dark"] },
  { name: "budget-editing", screen: "Budget, editing an amount", state: "Groceries Budgeted field holding 400+52, preview Comes to 452.00 beside it", appearances: ["light"] },
  { name: "to-budget-popover", screen: "Budget, To Budget popover", state: "Popover under the To Budget card: Assign to Underfunded with 1 envelope, $34.75, Fund Goals for This Month dimmed, Hold for Next Month, Move to an Envelope", appearances: ["light"] },
  { name: "move-budget", screen: "Budget, Move budget sheet", state: "From Groceries to To Budget, 93.38", appearances: ["light"] },
  { name: "move-money-incoming", screen: "Move money sheet", state: "From an off-budget brokerage account to Checking, Where is this money from? with Savings or investments chosen and the Savings envelope", appearances: ["light"] },
  { name: "cover-overspending", screen: "Budget, Cover popover", state: "Beside Dining out's −34.75: Cover 34.75 overspent, To Budget chosen, Split… and Cover", appearances: ["light"] },
  { name: "envelope-menu", screen: "Budget, envelope context menu", state: "Right-click on Groceries showing the full menu, with Close Envelope…, Archive and Delete… at the end", appearances: ["light"] },
  { name: "close-envelope", screen: "Budget, Close dialog", state: "An envelope with money left: Left over, two rows under Where it goes with To Budget reading the rest and one envelope with a typed amount, each with its before and after line, Close Envelope enabled", appearances: ["light"] },
  { name: "wallet", screen: "Wallet", state: "Summary with Left on gift cards, On transit cards and Owed on credit cards; gift, credit, debit and transit sections; Used up lane collapsed with a count", appearances: ["light", "dark"] },
  { name: "wallet-add-card", screen: "Wallet, Add a card sheet", state: "Gift chosen, design preview with Change Design…, Name, Balance, Where it came from set to A gift, Income envelope, Set aside in Gift cards (new envelope), Number, PIN, Expires", appearances: ["light"] },
  { name: "accounts", screen: "Accounts", state: "On budget, Off budget and Closed sections with Cleared, Uncleared and Balance", appearances: ["light", "dark"] },
  { name: "new-account", screen: "Accounts, New account sheet", state: "Type set to Credit card, Owed today filled", appearances: ["light"] },
  { name: "add-transaction", screen: "Add transaction sheet", state: "Lakeside Pharmacy, 23.00 Payment, Household, Checking, today, Allergy refill #medical in notes", appearances: ["light"] },
  { name: "register", screen: "Checking register", state: "Balance chart, filter row, cleared and uncleared rows, transfers, tagged notes and a car loan payment", appearances: ["light", "dark"] },
  { name: "move-money", screen: "Move money sheet", state: "200.00 from Checking to Savings with Now and After balances", appearances: ["light"] },
  { name: "loan-payment", screen: "Move money sheet, loan payment", state: "412.00 from Checking to Car loan, Interest about 80.20 filled in, Principal 331.80, balance after the payment", appearances: ["light", "dark"] },
  { name: "reconcile", screen: "Register, reconciling", state: "Checking with the Reconcile bar, statement balance 50,927.30, Cleared 50,927.30, Difference 0.00, Finish enabled", appearances: ["light"] },
  { name: "loan-details", screen: "Loan details sheet", state: "Car loan being paid: Paying it now? Yes, Payment 412.00, Balance includes unpaid interest off, Check the rate Once a year, More Options open with Interest builds, Last payment, Unpaid interest so far, Payment day, Lender", appearances: ["light", "dark"] },
  { name: "loan-rate-popover", screen: "Loan page, Interest rate popover", state: "Car loan: Rate 7.25, From Today, Not the APR caption, More Options, All Rates…, Cancel and Save", appearances: ["light", "dark"] },
  { name: "loan-not-paying", screen: "Loan account page", state: "Car loan not being paid: Balance owed, Including interest about, Interest rate, context line with Change…, Details closed", appearances: ["light", "dark"] },
  { name: "loan-whole-payment", screen: "Account register (car loan)", state: "Needs you row Part of the payment on Oct 12 was interest, its line about 80.20 of interest, Split Payment… button", appearances: ["light", "dark"] },
  { name: "savings-interest-setup", screen: "Interest on Savings sheet", state: "No rate yet, Rate empty with APY, On interest day on Ask me, More Options open with Interest arrives Every month, Last arrived on the last month-end, Goes to Interest", appearances: ["light", "dark"] },
  { name: "savings-interest-waiting", screen: "Savings account page", state: "Six months waiting: Add All 6, three month rows with rate and dates, Skip, Edit… and Add on the first, a row for 3 more months of interest with its total and Show Them", appearances: ["light", "dark"] },
  { name: "import-interest", screen: "Import transactions sheet", state: "Savings account file with the bank's interest row a few cents from our estimate under Is this the interest?, the Use, Keep and Add both choice with nothing chosen yet", appearances: ["light", "dark"] },
  { name: "update-value", screen: "Update value sheet", state: "Brokerage, new value 33,120.00, balance before 31,800.00, change +1,320.00, Details open", appearances: ["light"] },
  { name: "bills", screen: "Bills, List", state: "List view; Needs you with one missed and one due today; Coming up with rent, phone, internet, streaming; Paychecks with the paycheck; Paid, Paused and Ended folded", appearances: ["light", "dark"] },
  { name: "bill-pay-part", screen: "Bills, Mark Paid popover", state: "Rent with Paid on today and less than the bill typed in Amount, The other … with Still due chosen over That's all", appearances: ["light"] },
  { name: "bill-loan-pay", screen: "Bills, Mark Paid sheet for a loan bill", state: "A mortgage: Paid on and Amount, How much is principal, and how much is interest? with Interest marked about, Escrow and Principal, each with its envelope, and the unticked Budget checkbox for Loan Principal", appearances: ["light"] },
  { name: "loan-pay-extra", screen: "Bills, Mark Paid sheet for a loan bill", state: "Car loan with more than the bill typed in Amount, Interest about and Principal taking the rest, each with its envelope", appearances: ["light"] },
  { name: "home-card-editor", screen: "Reports, Add Card gallery, Customize… sheet for Net worth", state: "Add Net worth sheet: Name Home, Show Trend, More Options open with one filter Account / one of / House and Mortgage, preview Home card at 45,000.00", appearances: ["light"] },
  { name: "refinance-split", screen: "Accounts, Add transaction sheet", state: "A 6,000.00 Deposit to Checking from Closing agent, split: 10,000.00 from New mortgage (← From New mortgage) with Loan Principal in the envelope pop-up under it, and -4,000.00 in Interest and Fees", appearances: ["light"] },
  { name: "sale-split", screen: "Add transaction sheet, split", state: "A 95,300.00 Deposit into Checking from Closing agent, split into ← From House 120,000.00 with Savings in the envelope menu under it, -700.00 in Interest and Fees and -24,000.00 in Home Costs, Add Transaction enabled", appearances: ["light"] },
  { name: "bills-calendar", screen: "Bills, Calendar", state: "This month by day, one missed bill, paid bills, a faded paused bill, one day selected with its cards and To pay total below", appearances: ["light", "dark"] },
  { name: "automations", screen: "Automations, Scheduled", state: "Needs you with one missed one-time payment and Post Today; Coming up with a weekly Checking → Savings move marked counts in Left to pay, new tires once, a tax refund expected; Paused and Finished folded", appearances: ["light", "dark"] },
  { name: "bill-editor", screen: "Bills, bill editor", state: "Internet, Type Bill, Direction Money out, Exactly, Auto-post, 3rd and last day, More Date Options open with Ends after 24 times", appearances: ["light"] },
  { name: "bill-editor-split", screen: "Bills, bill editor, Split", state: "A phone and internet bundle with the Split section open: Phone with its own amount, Internet showing the rest, Add Split Line", appearances: ["light"] },
  { name: "goals", screen: "Goals", state: "New laptop on track, Japan trip behind, Winter tires reached with Close Goal, Vet bill in the Archive", appearances: ["light", "dark"] },
  { name: "goal-reached", screen: "Goals, a goal reaching its target", state: "New laptop's target set to its balance, ring closed with the check and Reached", appearances: ["light"] },
  { name: "rule-editor", screen: "Rules, rule editor", state: "When imported payee contains GREENLEAF, then set payee to Greenleaf Market and envelope to Groceries", appearances: ["light"] },
  { name: "rule-apply", screen: "Rules, Apply to existing transactions", state: "Three Greenleaf Market transactions, two ticked, one reconciled row flagged, Apply to 2", appearances: ["light"] },
  { name: "import-bill-offer", screen: "Import transactions sheet", state: "A new row from the landlord smaller than the rent, a ticked Put toward Rent for Dec 1 checkbox, The other … with Still due chosen", appearances: ["light"] },
  { name: "dashboard", screen: "Reports, Dashboard tab", state: "The five Veritas cards (Where your money went, Net profit, Debt paydown, Bills this month, Goals progress) then Net worth, Money flow by envelope and Balance with bills, with Your reports and All reports below", appearances: ["light", "dark"] },
  { name: "card-gallery", screen: "Reports, Add Card gallery", state: "Suggested chosen, previews of Where your money went, Net profit, Debt paydown, Bills this month and Goals progress, Customize… and Add Card", appearances: ["light"] },
  { name: "register-graph", screen: "Checking register, Balance over time card", state: "This year in the date menu, the change since January 1 at the top right, the pointer resting on one day with its balance callout", appearances: ["light", "dark"] },
  { name: "net-profit", screen: "Reports, Net profit", state: "June to November 2026, Income, Expenses, Net profit, Debt paydown, Savings and Net cash flow", appearances: ["light", "dark"] },
  { name: "sankey", screen: "Reports, Money flow", state: "Last full month, income on the left flowing to groups, envelopes, Debt paydown, Savings and Unallocated", appearances: ["light", "dark"] },
  { name: "custom-report", screen: "Reports, Custom reports", state: "Spending by envelope, bar chart and table, Last 6 months", appearances: ["light", "dark"] },
  { name: "forecast", screen: "Forecast", state: "12-month horizon with its likely range, Compare at 12 months and the Goals ETAs", appearances: ["light", "dark"] },
  { name: "what-ifs", screen: "Forecast, comparing what-ifs", state: "Baseline plus Japan in March and Raise from February, Compare at 6 months", appearances: ["light"] },
  { name: "tax-setup", screen: "Tax, Choose Envelopes and Tags dialog", state: "Gifts in Charitable giving, Paycheck in W-2 income, #medical mapped to Medical and #hsa to HSA contributions", appearances: ["light"] },
  { name: "statements", screen: "Reports, Statements", state: "Balance sheet of the synthetic sample budget, titled Our Budget, as of October 20, 2026", appearances: ["light", "dark"] },
  { name: "tax-pdf", screen: "Tax summary PDF", state: "Cover, the first page of the summary and the back page", appearances: ["light"] },
  { name: "wrapped-story", screen: "Reports, Wrapped story", state: "The biggest-month moment, playing full window", appearances: ["dark"] },
  { name: "wrapped-wall", screen: "Reports, Wrapped whole year", state: "That was 2026. with eight tiles, amounts hidden", appearances: ["dark"] },
  { name: "wrapped-pdf", screen: "Wrapped PDF export", state: "Cover, contents, the ledger and a back page of the annual report PDF", appearances: ["light"] },
  { name: "magic-money-consent", screen: "Magic Money, consent sheet", state: "Let an AI app read this budget? with the default choices, Everything It Can Read closed, What to share with payees shown, Exact amounts and All shared, Cancel and Allow Access", appearances: ["light"] },
  { name: "magic-money-connect", screen: "Magic Money, Connect", state: "Access for AI apps on, the three setup steps with Copy Setup Prompt, Set It Up by Hand closed, No AI app has read this budget yet, What It Can See closed", appearances: ["light"] },
  { name: "magic-money-snapshot", screen: "Magic Money, snapshot card", state: "Or copy a snapshot into any AI chat with What It Includes open: Hide payee names off, Hide notes on, Include transactions on with Last 3 months, Amounts Exact, Choose Accounts… and Choose Envelopes…, then Copy Snapshot and Instructions and Paste a Reply", appearances: ["light"] },
  { name: "magic-money-suggestions", screen: "Magic Money, Suggestions", state: "A pasted reply with two suggestions waiting, one setting an envelope's budget and one moving budget back to To Budget; retake after the card redesign", appearances: ["light"] },
  { name: "import-actual", screen: "Setup, after importing from Actual", state: "Does this match your old budget?, 7 accounts, 9 envelopes and 6 bills, That Looks Right", appearances: ["light"] },
  { name: "import-ynab", screen: "Import from YNAB sheet", state: "What kind of account is each one?, Checking and Credit card chosen, Continue enabled", appearances: ["light"] },
  { name: "import-bank-file", screen: "Import transactions sheet", state: "january.qif into Checking, two new rows ticked, Fernwood Market linked to your entry, Import 2 Transactions", appearances: ["light"] },
  { name: "settings", screen: "Settings, Celebrations & nudges", state: "The three celebration switches and bill reminders on, Due in 3 days, Explanations and hints on Some experience", appearances: ["light"] },
  { name: "settings-accent", screen: "Settings, Appearance", state: "System selected in light and Dark in dark, sixteen accents with Amethyst chosen, the App icon picker with Standard chosen", appearances: ["light", "dark"] },
  { name: "sidebar-settings", screen: "Settings, Sidebar", state: "The nine sections ticked, each with up and down arrows, Start on Budget", appearances: ["light"] },
  { name: "settings-backups", screen: "Settings, Backups", state: "The stub's /stub/Backups folder, Daily schedule, Last backup Never, Back Up Now, and Budgets on this Mac listing Cabin, Archive, which can't be found, and the top of Boat", appearances: ["light"] },
  { name: "palette", screen: "Go to Anything (⌘K)", state: "sav typed, Savings account with its balance highlighted", appearances: ["light"] },
];

export function shotFor(name: string): Shot {
  const shot = screenshots.find((s) => s.name === name);
  if (!shot) throw new Error(`Screenshot "${name}" isn't in src/data/screenshots.ts`);
  return shot;
}
