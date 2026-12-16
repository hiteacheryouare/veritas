import Foundation

/// Everything Veritas says during onboarding, in its own first-person voice.
/// The lesson, income, assign and ready lines make claims about money, so they
/// carry the Finance review (docs/finance/).
public enum OnboardingWords {
	public enum Hello {
		public static let title = "Hi, I'm Veritas."
		public static let line = "I'll help you set up a budget. It takes about five minutes."
		public static let start = "Let's start"
		public static let returnHint = "or press Return"
	}

	public enum Source {
		public static let title = "Are you coming from another app?"
		public static let line = "I can bring your accounts, envelopes and history with you."
		public static let actualTitle = "Actual Budget"
		public static let actualLine = "The .zip from Export data"
		public static let ynabTitle = "YNAB"
		public static let ynabLine = "The CSV export from your plan"
		public static let bankFileTitle = "Bank file"
		public static let bankFileLine = "QIF or OFX from your bank"
		public static let freshTitle = "No, I'm starting fresh"
	}

	public enum Import {
		public static let title = "Drop your Actual budget here."
		public static let dropTitle = "Drag the .zip here"
		public static let choose = "Choose a file…"
		public static let ynabTitle = "Drop your YNAB export here."
		public static let ynabDropTitle = "The .zip YNAB emails you, or its two CSV files"
		public static let ynabChoose = "Choose files…"
		public static let working = "Reading your budget…"
		public static let foundTitle = "Here's what I found."
		public static let confirm = "That looks right"
		public static let another = "Choose a different file"
		public static let accounts = "accounts"
		public static let envelopes = "envelopes"
		public static let bills = "bills"
	}

	public enum Experience {
		public static let title = "Have you budgeted this way before?"
		public static let line = "In Veritas you give the money you have right now a place to go, envelope by envelope, until there's nothing left to place."
		public static let experiencedTitle = "Yes, I know how this works"
		public static let experiencedLine = "Skip the lesson"
		public static let someTitle = "A little"
		public static let someLine = "A one-minute lesson"
		public static let newTitle = "No, this is new to me"
		public static let newLine = "A one-minute lesson"
	}

	public enum Lesson {
		public static let title = "Here's a paycheck. Drag it into the envelopes."
		public static let line = "Drop it on an envelope to fill it. Keep going until nothing is left."
		public static let clickNote = "You can also click an envelope."
		public static let openEnvelopeNote = "Vacation gets what's left. Fill the others first."
		public static let doneTitle = "That's the whole idea."
		public static let doneLine = "Each time income arrives, you place it until To Budget is $0. Savings and loan payments get envelopes too. Spending comes out of the envelope you pick."
		public static let overspendLine = "If you spend more than an envelope holds, the difference comes out of next month's To Budget."
		public static let skip = "Skip the lesson"
		public static let next = "Set up my budget"
		public static let toBudget = "To Budget"
		public static let oneLeft = "One envelope left."

		public static func note(placedInto id: PaycheckLesson.Envelope.ID) -> String? {
			switch id {
			case "rent": "Rent is set aside for the month."
			case "groceries": "Groceries are set aside for the month."
			case "student-loan": "The loan payment is set aside before it's due."
			case "fun": "Fun money, planned on purpose."
			default: nil
			}
		}

		public static func need(_ amount: String) -> String { "Needs \(amount)" }
		public static let leftover = "Whatever's left"
	}

	public enum Basics {
		public static let title = "What should I call this budget?"
		public static let currency = "Currency"
		public static let namePlaceholder = "Budget name"
	}

	public enum Income {
		public static let title = "How much lands in your account from a typical paycheck?"
		public static let line = "The deposit your bank shows, after taxes and other deductions."
		public static let cadence = "How often?"
		public static let amountLabel = "Take-home pay"
	}

	public enum PaycheckSavings {
		public static let title = "Do you contribute to any of these from your paycheck?"
		public static let retirementTitle = "A 401(k)"
		public static let healthSavingsTitle = "An HSA"
	}

	public enum BankFile {
		public static let title = "Bring in your bank file."
		public static let line = "A QIF or OFX file from your bank. I show you what's in it before anything is added."
		public static let account = "Add it to"
		public static let choose = "Choose a file…"
		public static let chooseAnother = "Choose a different file"
		public static let csvElsewhere = "That's a CSV. Choose an OFX, QFX or QIF file here. After setup, import a CSV from File, Import Transactions…"

		public static func added(_ count: Int, into account: String) -> String {
			count == 1 ? "Added 1 transaction to \(account)." : "Added \(count) transactions to \(account)."
		}
	}

	public enum Backups {
		public static let title = "Where should backups go?"
		public static let line = "The first time you open or save a budget each day, I copy it to a folder you choose."
		public static let suggestion = "~/Documents/Veritas Backups"
		public static let choose = "Choose folder…"
		public static let skip = "Skip for now"
		public static let panelPrompt = "Use as Backup Folder"
		public static let panelMessage = "Choose where Veritas keeps backups. Veritas Backups in Documents is a good place."

		public static func chosen(_ path: String) -> String { "Backups go to \(path)." }
	}

	public enum Accounts {
		public static let title = "Which accounts do you use?"
		public static let line = "Enter today's balances."
		public static let add = "Add another account"
		public static let owedPlaceholder = "Amount owed"
		public static let balancePlaceholder = "Balance"
	}

	public enum Envelopes {
		public static let title = "Pick some envelopes to start with."
		public static let line = "I picked the usual ones. Click to add or remove."
		public static let addOwn = "Add your own"
		public static let ownPlaceholder = "Envelope name"
	}

	public enum Assign {
		public static let title = "Now place your money in envelopes."
		public static let overLine = "You've assigned more than you have. Lower an envelope until To Budget is back to zero."

		public static func line(zero: String) -> String { "Fill the envelopes until To Budget reads \(zero)." }
		public static let open = "Open my budget"
		public static let later = "I'll do this later"
		public static let toBudget = "To Budget"
		public static let nextPaycheck = "Income you add later lands in To Budget. Place it the same way."

		public static func fillRest(into name: String) -> String { "Put the rest in \(name)" }
		public static func assigned(_ month: String) -> String { "\(month) is assigned." }
	}

	public enum Ready {
		public static let title = "Your budget is ready."
		public static let open = "Open my budget"

		public static func line(toBudget: String, month: String, isAssigned: Bool, isOver: Bool = false) -> String {
			if isOver { return "\(month) is overbudgeted by \(toBudget)." }
			return isAssigned ? "\(month) is assigned." : "\(month) has \(toBudget) left to assign."
		}
	}

	public enum Chrome {
		public static let back = "Back"
		public static let `continue` = "Continue"
		public static let close = "Close"
		public static let budgetChanged = "A different budget is open now. Close this and start again from File, New Budget."
	}

	public enum Nudge {
		public static let line = "This month's money isn't assigned yet."
		public static let action = "Assign it"
	}
}
