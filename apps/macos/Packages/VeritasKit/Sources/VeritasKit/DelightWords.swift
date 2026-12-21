/// The rotating lines that may play (design/system.md §9). These are the
/// starter pools; the content-writer pass fills them out. Money figures,
/// errors and confirmations never draw from here.
public enum DelightWords {
	public static let loadingLines = [
		"Carrying the one…",
		"Lining up the decimal points…",
		"Licking the envelopes…",
		"Asking the receipts what happened…",
		"Checking under the couch cushions…",
		"Finding the receipt from March…",
		"Ironing the twenties…",
		"Balancing the books on one finger…"
	]

	public enum Empty {
		public static let billsTitles = ["Nothing's due. Enjoy that. 🧾", "Quiet month for bills.", "No bills on the calendar."]
		public static let billsMessage = "Bills you add show here with their next due date."
		public static let goalsTitles = ["No goals yet. Dream a little. 🎯", "Nothing to save for? Lucky."]
		public static let goalsMessage = "A goal is an envelope with a target amount and a date."
		public static let suggestionsTitles = ["Your AI hasn't sent anything back.", "Inbox zero, AI edition."]
		public static let suggestionsMessage = "Changes an AI app suggests land here for you to approve."
	}
}
