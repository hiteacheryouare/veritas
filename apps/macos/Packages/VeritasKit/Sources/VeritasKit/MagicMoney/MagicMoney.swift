/// The three parts of Magic Money, switched in its toolbar.
public enum MagicMoneyTab: String, CaseIterable, Hashable, Sendable {
	case ask
	case connect
	case suggestions

	public var title: String {
		switch self {
		case .ask: "Ask"
		case .connect: "Connect"
		case .suggestions: "Suggestions"
		}
	}
}

public enum MagicMoneyWords {
	public static let title = "Magic Money"
	public static let symbol = "wand.and.stars"

	public static let askMenu = "Ask Mo Nee"
	public static let askHelp = "Ask Mo Nee (⇧⌘A)"
	public static let connectMenu = "Connect an AI App"
	public static let copySnapshotMenu = "Copy a Snapshot for an AI App…"
	public static let pasteReplyMenu = "Paste an AI Reply"
	public static let settingsMenu = "Magic Money Settings…"
	public static let open = "Open Magic Money"

	public static func reviewMenu(_ waiting: Int) -> String {
		switch waiting {
		case 0: "Review Suggestions"
		case 1: "Review 1 Suggestion"
		default: "Review \(waiting) Suggestions"
		}
	}

	public static func toReview(_ waiting: Int) -> String {
		waiting == 1 ? "1 suggestion to review" : "\(waiting) suggestions to review"
	}

	public static let review = "Review"

	public static let connectTitle = "Connect an AI app"
	public static let connectLine = "An AI app you connect can read this budget and send back Suggestions for you to approve or dismiss."
	public static let snapshotTitle = "Or copy a snapshot into any AI chat"
	public static let snapshotLine = "When you paste the chat's reply back here, anything it wants to change waits in Suggestions."
	public static let copySnapshot = "Copy Snapshot and Instructions"
	public static let copiedSnapshot = "Copied Snapshot and Instructions"
	public static let pasteReply = "Paste a Reply"
	public static let openReply = "Open a Reply File…"
	public static let showSnapshot = "Show the Snapshot"

	public static let askOffTitle = "Mo Nee is off"
	public static let askOffLine = "Mo Nee answers questions about this budget, like what you spent on groceries last month."
	public static let askUnavailableTitle = "Mo Nee can't run on this Mac"
	public static let turnOnAsk = "Turn On Mo Nee"
	public static let connectInstead = "Connect an AI App Instead"
	public static let askField = "Ask about this budget"

	public static let emptyLine = "Ask your AI app about your budget, and any change it suggests shows up here for you to approve or dismiss."
	public static let copyInstructions = "Copy Instructions"
	public static let remove = "Remove Suggestion"
	public static let removeQuestion = "Remove this suggestion?"
	public static let dismiss = "Dismiss"

	public static let settingsLink = "Set Up in Magic Money"
}
