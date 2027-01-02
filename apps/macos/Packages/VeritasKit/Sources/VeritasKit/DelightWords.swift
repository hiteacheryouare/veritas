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
		"Adding it up twice…",
		"Rolling the dimes…",
		"Opening the mail…",
		"Finding a pen that works…",
		"Feeding the calculator a new roll of tape…",
		"Labeling the envelopes…",
		"Clearing off the kitchen table…",
		"Dusting off the ledger…",
		"Pulling up a chair…",
		"Writing it in pencil first…",
		"Checking the column totals…",
		"Finding the stapler…",
		"Squaring up the stack…",
		"Tucking the cash into the right envelope…",
		"Sorting the coupons by date…",
		"Lining up the months…",
		"Turning the calendar page…",
		"Finding last year's folder…",
		"Smoothing out a dollar for the vending machine…",
		"Emptying the coin jar onto the table…",
		"Flipping to a fresh page…",
		"Making room on the fridge for the envelope…",
		"Remembering what that subscription was for…",
		"Unpacking the grocery run…",
		"Unfolding the card statement…",
		"Pouring a second cup of coffee…",
		"Moving the fruit bowl off the paperwork…",
		"Writing the date at the top of the page…",
		"Starting a pile for tax season…"
	]

	public enum Empty {
		public static let billsTitles = [
			"Rent day isn't on here yet.",
			"No bills or paychecks yet.",
			"Payday isn't on here yet."
		]
		public static let billsMessage = "Add the rent, the phone bill or your paycheck, and you'll see what's left to pay and what's still coming in."

		public static let scheduledTitles = [
			"Nothing scheduled yet.",
			"No scheduled transactions yet.",
			"Nothing lined up for later."
		]
		public static let scheduledMessage = "Schedule a payment you'll make once, like new tires for the car, or a move to savings that repeats, and it waits here until its date."

		public static let goalsTitles = [
			"Something to save up for? 🎯",
			"No goals yet.",
			"Room for a goal or two.",
			"No goals on the fridge yet."
		]
		public static let goalsMessage = "A goal is an envelope with a target amount and, if you like, a date to reach it by."

		public static let suggestionsTitles = [
			"No suggestions waiting.",
			"Nothing to approve right now.",
			"The suggestion box is empty."
		]

		public static let whatIfsTitles = [
			"No what-ifs yet.",
			"Nothing hypothetical yet.",
			"No what-ifs on the table.",
			"Nothing to try out yet."
		]
		public static let whatIfsMessage = "A what-if changes one thing, like a purchase or a raise, and shows what it does to your forecast."

		public static let accountsTitles = [
			"Your accounts start here.",
			"No accounts yet.",
			"The account your paycheck lands in is a good place to start."
		]
		public static let accountsMessage = "Add a checking account, a card or a loan to see its balance and register."

		public static let registerTitles = [
			"A fresh register.",
			"No transactions yet.",
			"A clean page.",
			"Nothing written down yet."
		]
		public static let registerMessage = "Transactions you add or import show here, with a running balance."

		public static let combinedRegisterTitles = [
			"Nothing written down in these accounts yet.",
			"No transactions yet.",
			"A clean page for these accounts."
		]
		public static let combinedRegisterMessage = "Transactions from these accounts show here together, newest first."

		public static let rulesTitles = [
			"No rules yet.",
			"Nothing on autopilot yet.",
			"No rules on the books yet."
		]
		public static let rulesMessage = "A rule fills in an envelope, payee or note on transactions that match it, so you stop doing it by hand."

		public static let tagsTitles = [
			"No tags yet.",
			"Nothing tagged yet.",
			"No #tags so far."
		]
		public static let tagsMessage = "Tag a transaction by typing # and a word in its note, or bring in the tags your notes already have."

		public static let dashboardsTitles = [
			"Nothing pinned up yet.",
			"No dashboards yet.",
			"Room for a dashboard."
		]
		public static let dashboardsMessage = "Make a dashboard to keep the reports you check most on one page."

		public static func dashboardTitles(_ name: String) -> [String] {
			["Nothing on \(name) yet.", "\(name) is a blank page.", "\(name) has room for cards."]
		}

		public static let dashboardMessage = "Add cards for spending, net worth or a forecast, and arrange them however you like."

		public static let wrappedArchiveTitles = [
			"No past years yet.",
			"No years wrapped yet.",
			"The shelf is empty for now."
		]
		public static let wrappedArchiveMessage = "This year's Wrapped opens in December, and every finished year stays here to watch again."

		public static let recentBudgetsTitles = [
			"No recent budgets.",
			"Nothing opened lately.",
			"No budgets opened yet."
		]
		public static let recentBudgetsMessage = "Budgets you open show up here, and Open Other… finds any other budget file."
	}
}
