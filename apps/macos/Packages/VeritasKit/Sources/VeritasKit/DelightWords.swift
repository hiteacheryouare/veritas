/// The rotating lines that may play (design/system.md §9). An empty screen
/// picks one title per visit and keeps its sentence fixed; the loading line
/// changes on its own clock. Money figures, errors and confirmations never
/// draw from here.
public enum DelightWords {
	public static let loadingLines = [
		"Carrying the one…",
		"Lining up the decimal points…",
		"Licking the envelopes…",
		"Asking the receipts what happened…",
		"Checking under the couch cushions…",
		"Finding the receipt from March…",
		"Ironing the twenties…",
		"Balancing the books on one finger…",
		"Sharpening the pencils…",
		"Uncrumpling the receipts…",
		"Sorting the shoebox…",
		"Stacking the pennies…",
		"Adding it up twice…",
		"Rolling the dimes…",
		"Opening the mail…",
		"Finding a pen that works…",
		"Feeding the calculator a new roll of tape…",
		"Labeling the envelopes…",
		"Clearing off the kitchen table…",
		"Turning the receipts face up…",
		"Matching receipts to statements…",
		"Dusting off the ledger…",
		"Pulling up a chair…",
		"Writing it in pencil first…",
		"Checking the column totals…",
		"Finding the stapler…",
		"Squaring up the stack…",
		"Tucking the cash into the right envelope…",
		"Sorting the coupons by date…",
		"Reading the fine print…",
		"Lining up the months…",
		"Turning the calendar page…",
		"Counting the tally marks…",
		"Finding last year's folder…",
		"Untangling the paper clips…",
		"Gathering the stray receipts…",
		"Clearing the calculator…",
		"Putting the checkbook back in the drawer…",
		"Licking the stamps…",
		"Smoothing out a dollar for the vending machine…",
		"Emptying the coin jar onto the table…",
		"Checking the math on the coffee…",
		"Flipping to a fresh page…",
		"Making room on the fridge for the envelope…"
	]

	public enum Empty {
		public static let billsTitles = [
			"Nothing's due. Enjoy that. 🧾",
			"Quiet month for bills.",
			"No bills on the calendar.",
			"No bills yet.",
			"The bill calendar is clear."
		]
		public static let billsMessage = "Bills you add show here with their next due date."

		public static let goalsTitles = [
			"No goals yet. Dream a little. 🎯",
			"Nothing to save for? Lucky.",
			"No goals yet.",
			"Room for a goal or two.",
			"No goals on the fridge yet."
		]
		public static let goalsMessage = "A goal is an envelope with a target amount and a date."

		public static let suggestionsTitles = [
			"Nothing from your AI app yet",
			"Your AI app hasn't sent anything back.",
			"Inbox zero, AI edition.",
			"No suggestions waiting."
		]

		public static let whatIfsTitles = [
			"No what-ifs yet 🔮",
			"Nothing hypothetical yet.",
			"No what-ifs on the table.",
			"The crystal ball is idle."
		]
		public static let whatIfsMessage = "A what-if changes one thing, like a purchase or a raise, and shows what it does to your forecast."

		public static let accountsTitles = [
			"Your accounts start here",
			"No accounts yet.",
			"Nothing in the accounts list yet."
		]
		public static let accountsMessage = "Add a checking account, a card or a loan to see its balance and register."

		public static let registerTitles = [
			"A fresh register 📭",
			"No transactions yet.",
			"A clean page.",
			"Nothing written down yet."
		]
		public static let registerMessage = "Transactions you add or import show here, with a running balance."

		public static let combinedRegisterTitles = [
			"Nothing here yet 📭",
			"No transactions yet.",
			"A clean page for these accounts."
		]
		public static let combinedRegisterMessage = "Transactions from these accounts show here together, newest first."

		public static let rulesTitles = [
			"No rules yet",
			"Nothing on autopilot yet.",
			"No rules to follow, yet.",
			"Every transaction by hand, so far."
		]
		public static let rulesMessage = "A rule fills in a category, payee or note on transactions that match it, so you stop doing it by hand."

		public static let tagsTitles = [
			"No tags yet",
			"Nothing tagged yet.",
			"No #tags so far."
		]
		public static let tagsMessage = "Type # and a word in a note to tag it. Tags show here."

		public static let dashboardsTitles = [
			"No dashboards",
			"No dashboards yet.",
			"Room for a dashboard."
		]
		public static let dashboardsMessage = "Dashboards you add show here."

		public static func dashboardTitles(_ name: String) -> [String] {
			["Nothing on \(name) yet", "\(name) is a blank page.", "\(name) has room for cards."]
		}

		public static let dashboardMessage = "Add cards for spending, net worth or a forecast, then arrange them."

		public static let wrappedArchiveTitles = [
			"No past years yet",
			"No years wrapped yet.",
			"The shelf is empty for now."
		]
		public static let wrappedArchiveMessage = "This year's Wrapped opens in December. Finished years stay here to watch again."

		public static let recentBudgetsTitles = [
			"No recent budgets",
			"Nothing opened lately.",
			"No budgets opened yet."
		]
		public static let recentBudgetsMessage = "Budgets you open show here. Open Other… finds a budget file."
	}
}
