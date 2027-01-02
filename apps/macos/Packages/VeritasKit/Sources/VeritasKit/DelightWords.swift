/// What each empty screen says: one title and one sentence
/// (design/system.md §9).
public enum DelightWords {
	public enum Empty {
		public static let billsTitle = "No bills or paychecks yet."
		public static let billsMessage = "Add the rent, the phone bill or your paycheck, and you'll see what's left to pay and what's still coming in."

		public static let scheduledTitle = "No scheduled transactions yet."
		public static let scheduledMessage = "Schedule a payment you'll make once, like new tires for the car, or a move to savings that repeats, and it waits here until its date."

		public static let goalsTitle = "No goals yet."
		public static let goalsMessage = "A goal is an envelope with a target amount and, if you like, a date to reach it by."

		public static let suggestionsTitle = "No suggestions waiting."

		public static let whatIfsTitle = "No what-ifs yet."
		public static let whatIfsMessage = "A what-if changes one thing, like a purchase or a raise, and shows what it does to your forecast."

		public static let accountsTitle = "No accounts yet."
		public static let accountsMessage = "Add a checking account, a card or a loan to see its balance and register."

		public static let registerTitle = "No transactions yet."
		public static let registerMessage = "Transactions you add or import show here, with a running balance."

		public static let combinedRegisterTitle = "No transactions yet."
		public static let combinedRegisterMessage = "Transactions from these accounts show here together, newest first."

		public static let rulesTitle = "No rules yet."
		public static let rulesMessage = "A rule fills in an envelope, payee or note on transactions that match it, so you stop doing it by hand."

		public static let tagsTitle = "No tags yet."
		public static let tagsMessage = "Type # and a word in a transaction's note to tag it, and the tag shows up here."

		public static let dashboardsTitle = "No dashboards yet."
		public static let dashboardsMessage = "Make a dashboard to keep the reports you check most on one page."

		public static func dashboardTitle(_ name: String) -> String { "Nothing on \(name) yet." }

		public static let dashboardMessage = "Add cards for spending, net worth or a forecast, and arrange them however you like."

		public static let wrappedArchiveTitle = "No past years yet."
		public static let wrappedArchiveMessage = "This year's Wrapped opens in December, and every finished year stays here to watch again."

		public static let recentBudgetsTitle = "No recent budgets."
		public static let recentBudgetsMessage = "Budgets you open show up here, and Open Other… finds any other budget file."
	}
}
