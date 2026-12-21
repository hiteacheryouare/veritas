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
	public static let connectMenu = "Connect an AI App…"
	public static let copySnapshotMenu = "Copy Snapshot for AI…"
	public static let pasteReplyMenu = "Paste an AI Reply…"
	public static let settingsMenu = "AI Settings…"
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
	public static let connectLine = "It reads this budget through Veritas and can suggest changes."
	public static let snapshotTitle = "No connection? Copy a snapshot."
	public static let snapshotLine = "Paste it into any AI chat, then paste the reply back here."
	public static let copySnapshot = "Copy Snapshot and Instructions"
	public static let copiedSnapshot = "Copied Snapshot and Instructions"
	public static let pasteReply = "Paste a Reply"
	public static let openReply = "Open a Reply File…"
	public static let showSnapshot = "Show the snapshot"

	public static let askOffTitle = "Mo Nee is off"
	public static let askOffLine = "Turn Mo Nee on to ask questions about this budget. The answers come from this Mac."
	public static let askUnavailableTitle = "Mo Nee can't run on this Mac"
	public static let turnOnAsk = "Turn On Mo Nee"
	public static let connectInstead = "Connect an AI App Instead"
	public static let askField = "Ask about your budget…"

	public static let emptyTitle = "Nothing from your AI app yet"
	public static let emptyLine = "Ask it something about your budget, and anything it wants to change shows up here for you to approve."
	public static let copyInstructions = "Copy Instructions"
	public static let remove = "Remove Suggestion"
	public static let removeQuestion = "Remove this suggestion?"
	public static let decline = "Decline"

	public static let settingsLink = "Set Up in Magic Money"
}
