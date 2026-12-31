import VeritasCore

/// The parts of Magic Money's one page a menu item or ⌘K can bring into view.
public enum MagicMoneyPart: Hashable, Sendable {
	case suggestions
	case connection
	case snapshot
}

public enum MagicMoneyWords {
	public static let title = "Magic Money"
	public static let symbol = "wand.and.stars"

	public static let connectMenu = "Connect an AI App"
	public static let copySnapshotMenu = "Copy a Snapshot for an AI App…"
	public static let pasteReplyMenu = "Paste an AI Reply"
	public static let settingsMenu = "Magic Money Settings…"

	public static func reviewMenu(_ waiting: Int) -> String {
		switch waiting {
		case 0: "Review Suggestions"
		case 1: "Review 1 Suggestion"
		default: "Review \(waiting) Suggestions"
		}
	}

	public static let suggestionsTitle = "Suggestions"
	public static let connectExplainer = "An AI app is a chatbot you ask questions in everyday words, and it answers the way a person would."
	public static let connectTitle = "Connect an AI app"
	public static let connectLine = "Connect an AI app on this Mac, and you can ask it things like where last month's grocery money went. It answers from this budget, and any change it suggests waits here until you approve or dismiss it."
	public static let accessToggle = "Let AI apps on this Mac read this budget"
	public static let turnOffQuestion = "Turn off access for AI apps?"
	public static let turnOffLine = "AI apps won't be able to read this budget anymore, but they may keep what they've already read."
	public static let turnOff = "Turn Off"
	public static let snapshotTitle = "Or copy a snapshot into any AI chat"
	public static let snapshotLine = "A snapshot is this budget's figures written out as text, for an AI chat that can't connect. The company that runs the chat receives everything you paste. When you bring its reply back here, any change it suggests waits for you to approve or dismiss."

	public enum Setup {
		public static let copyStep = "Copy the setup prompt, which tells your AI app how to find this budget."
		public static let pasteStep = "Paste it into a chat with your AI app. It adds this budget to its own settings, or tells you where to add it yourself."
		public static let askStep = "Ask it something, like how much is left for groceries this month."
		public static let byHand = "Set It Up by Hand"
		public static let byHandLine = "If you'd rather edit your AI app's MCP settings yourself, paste this in and it can find this budget."
		public static let copyByHand = "Copy MCP Settings"
		public static let copiedByHand = "Copied MCP Settings"
		public static let neverRead = "No AI app has read this budget yet."
		public static func lastRead(_ when: String) -> String { "An AI app last read this budget \(when)." }
		public static let whatItSees = "What It Can See"
	}

	public static let whatItIncludes = "What It Includes"
	public static func choices(_ title: String, hidden: Int) -> String {
		switch hidden {
		case 0: title
		case 1: "\(title), with 1 thing hidden"
		default: "\(title), with \(hidden) things hidden"
		}
	}

	public static func choose(_ title: String, leftOut: Int) -> String {
		leftOut == 0 ? "\(title)…" : "\(title) (\(leftOut) Left Out)…"
	}

	/// What someone is told before an AI app can read their budget (docs/finance/proposals.md PROP-10).
	public enum Consent {
		public static let title = "Let an AI app read this budget?"
		public static let line = "Any AI app you connect can read this budget, so connect only ones you trust."
		public static func canRead(_ choices: SnapshotChoices) -> String {
			let reads = !choices.includesTransactions ? "your balances" : choices.hidePayees ? "your balances and transactions, without payee names" : "your balances, transactions and payees"
			return "It can read \(reads), along with your envelopes, goals, bills, paychecks and scheduled transactions."
		}
		public static let company = "What it reads may leave this Mac for the company that runs the app, whose terms decide what happens to it, and we can't take it back. Veritas itself sends nothing over the internet."
		public static let approval = "It can't change your budget, only suggest changes for you to approve or dismiss."
		public static let everything = "Everything It Can Read"
		public static func everythingItReads(_ choices: SnapshotChoices) -> [String] {
			var lines = [
				choices.leftOutAccountIds.isEmpty ? "The name and balance of every account, and your net worth" : "The name and balance of every account you haven't left out, and your net worth",
				"Your income and To Budget for this month and last month, and what's budgeted, spent and left in every envelope\(choices.leftOutCategoryIds.isEmpty ? "" : " you haven't left out")",
				"Your goals and how far along they are",
				choices.hidePayees ? "Missed and upcoming bills, paychecks and scheduled transactions, without their names and with a number in place of each payee" : "Missed and upcoming bills, paychecks and scheduled transactions, with their names and payees",
				"Net profit for this month so far and up to 6 full months before it"
			]
			if choices.includesTransactions {
				lines.append("Transactions from \(range(choices.transactionMonths)), with their dates, amounts and envelopes, and \(choices.hidePayees ? "a number in place of each payee's name" : "their payees")")
				lines.append(choices.hideNotes ? "No notes from your transactions" : "The notes on your transactions")
			}
			lines.append(amounts(choices.amounts))
			return lines
		}
		static func amounts(_ amounts: AiSnapshotAmounts) -> String {
			switch amounts {
			case .exact: "Exact amounts"
			case .roundTo10: "Amounts rounded to the nearest 10"
			case .roundTo100: "Amounts rounded to the nearest 100"
			case .percent: "Percentages in place of amounts"
			}
		}
		public static let share = "What to share"
		public static let accountsAndEnvelopes = "Accounts and envelopes"
		public static func leftOut(_ count: Int) -> String { count == 0 ? "All shared" : "\(count) left out" }
		public static let choose = "Choose…"
		public static let chooseLine = "Turn off anything you don't want to share."
		public static let accounts = "Accounts"
		public static let envelopes = "Envelopes"
		public static let back = "Back"
		static func range(_ months: UInt32) -> String {
			months == 1 ? "this month" : "the last \(months) months"
		}
		public static let turnedOff = "Turning access off later stops any new reading, but it can't take back what's already been read."
		public static let allow = "Allow Access"
	}

	public static let copySnapshot = "Copy Snapshot and Instructions"
	public static let copiedSnapshot = "Copied Snapshot and Instructions"
	public static let copySetupPrompt = "Copy Setup Prompt"
	public static let copiedSetupPrompt = "Copied Setup Prompt"

	/// What an AI app reads to set up the Veritas helper itself.
	public static func setupPrompt(serverName: String, command: String, budgetId: String, snippet: String) -> String {
		"""
		Please connect to a budget in Veritas, a budgeting app on this Mac, by adding a local MCP server named \(serverName) wherever you keep MCP servers, whether that's a settings screen or a config file. The server runs this command over stdio, with two arguments, --budget and \(budgetId):

		```
		\(command)
		```

		If the config takes JSON, this is the whole entry:

		```json
		\(snippet)
		```

		The command is a helper that comes inside Veritas, so there's nothing to install or download, and no account, key or URL to add. When you're done, say which file or setting you changed and whether the app has to restart before the Veritas tools show up. If you can't change your own settings, say exactly where this entry goes instead, so it can be pasted in by hand.

		Once you're connected, you can answer questions about the budget and suggest changes to it. You can't change it yourself. Each suggestion waits in Veritas until the person approves or dismisses it, and they read your reason for it word for word, so write that reason to them in plain English.
		"""
	}
	public static let pasteReply = "Paste a Reply"
	public static let openReply = "Open a Reply File…"
	public static let showSnapshot = "Show the Snapshot"

	public static let emptyLine = "Ask your AI app about your budget, and any change it suggests shows up here for you to approve or dismiss."
	public static let copyInstructions = "Copy Instructions"
	public static let approve = "Approve"
	public static let approveAnyway = "Approve Anyway"
	public static let dismiss = "Dismiss"
	public static func approve(_ count: Int) -> String { count == 0 ? approve : "\(approve) \(count)" }
	public static func dismiss(_ count: Int) -> String { count == 0 ? dismiss : "\(dismiss) \(count)" }
	public static func spokenApprove(_ count: Int) -> String { "\(approve(count)) \(count == 1 ? "change" : "changes")" }
	public static func spokenDismiss(_ count: Int) -> String { "\(dismiss(count)) \(count == 1 ? "change" : "changes")" }
	public static let dismissAll = "Dismiss All"
	public static func dismissAllQuestion(_ count: Int) -> String { "Dismiss all \(count) suggestions?" }
	public static let dismissAllLine = "You'll still find them under Earlier."
	public static let aiSays = "The AI app's reason"
	public static let quotedLine = "The quoted line is the AI app's reason"
	public static let quotedLines = "Each quoted line is the AI app's reason"
	public static let aiSaysHelp = "The reason is the AI app's own words, and we don't check anything in it."
	public static let columnsHelp = "The columns show what approving would change, worked out from your budget. \(aiSaysHelp)"
	/// A change in a group, as the arrow keys reach it. The last word is what VoiceOver says for a check box.
	public static func spoken(_ change: String, isChecked: Bool) -> String { "\(change) \(isChecked ? "Checked." : "Unchecked.")" }

	public static func spokenReason(_ reason: String) -> String { "The AI says: \(reason)" }
	public static let details = "Details"
	public static let showDetails = "Show Details"
	public static let hideDetails = "Hide Details"
	public static let earlier = "Earlier"
	public static let toBudget = "To Budget"
	/// The year only when it isn't this one.
	public static func toBudget(in month: Month, today: String = WorkspaceModel.today()) -> String {
		let name = month.date().map { $0.formatted(.dateTime.month(.wide)) }
		return "To Budget in \(name.flatMap { today.hasPrefix("\(month.year)-") ? $0 : nil } ?? ProposalWords.month(month))"
	}
	public static func received(_ label: String, in envelope: String) -> String { "\(label) in \(envelope)" }
	public static let before = "Before"
	public static let after = "After"
	/// What the checked changes do together, after a check box changes.
	public static func spokenTogether(_ group: ProposalGroup, format: MoneyFormat) -> String {
		let figures = group.toBudget.map { "\(toBudget(in: $0.month)), \(format.currency($0.after))." }
		return ((figures.isEmpty ? ["To Budget stays the same."] : figures) + group.warnings).joined(separator: " ")
	}
	public static func spokenFigure(subject: String, label: String, before: String?, after: String) -> String {
		before.map { "\(subject), \(label), goes from \($0) to \(after)" } ?? "\(subject), \(label), \(after)"
	}

	/// Labels under a suggestion's Details.
	public enum Fact {
		public static let date = "Date"
		public static let payee = "Payee"
		public static let account = "Account"
		public static let amount = "Amount"
		public static let countedBefore = "How it counts now"
		public static let whenAll = "When all of these match"
		public static let whenAny = "When any of these match"
		public static let then = "Then"
	}

	public static let remove = "Remove"
	public static let removeQuestion = "Remove these suggestions?"
	public static let removeLine = "They'll be gone from Earlier, and any changes you approved stay in your budget."

	public static let settingsLink = "Set Up in Magic Money"
}
