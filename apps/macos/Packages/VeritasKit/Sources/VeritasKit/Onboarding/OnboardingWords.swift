import Foundation
import VeritasCore

/// Everything onboarding says. Veritas is "we" and the reader is "you"; the
/// app never says "I", and neither do the answers it offers. The lesson,
/// income, assign and ready lines make claims about money, so they carry the
/// Finance review (docs/finance/).
public enum OnboardingWords {
	/// The name the core gives the paycheck bill (BL-5 rule 10).
	public static let paycheckBillName = "Paycheck"

	public enum Hello {
		public static let title = "Let's set up your budget."
		public static let line = "It takes about five minutes. Bring a budget over from Actual or YNAB, or start with what's in your accounts today."
		public static let start = "Let's start"
		public static let returnHint = "or press Return"
	}

	public enum Source {
		public static let title = "Are you bringing a budget from another app?"
		public static let line = "We bring your accounts, envelopes, bills and history across."
		public static let actualTitle = "Actual Budget"
		public static let actualLine = "The .zip from Export data"
		public static let ynabTitle = "YNAB"
		public static let ynabLine = "The CSV export from your plan"
		public static let bankFileTitle = "Bank file"
		public static let bankFileLine = "QIF or OFX from your bank"
		public static let freshTitle = "Starting fresh"
		public static let freshLine = "From today's balances"
	}

	public enum Import {
		public static let title = "Drop your Actual budget here."
		public static let line = "In Actual, Settings, Export data saves the .zip this needs."
		public static let dropTitle = "Drag the .zip here"
		public static let choose = "Choose a file…"
		public static let ynabTitle = "Drop your YNAB export here."
		public static let ynabLine = "Drop the .zip from YNAB's export, or the two CSV files inside it."
		public static let ynabDropTitle = "The .zip YNAB emails you, or its two CSV files"
		public static let ynabChoose = "Choose files…"
		public static let working = "Reading your budget…"
		public static let foundTitle = "Here's what we found."
		public static let foundLine = "Check the counts against your old app before you go on."
		public static let confirm = "That looks right"
		public static let another = "Choose a different file"
		public static let accounts = "accounts"
		public static let envelopes = "envelopes"
		public static let bills = "bills"
	}

	public enum Experience {
		public static let title = "Have you budgeted with envelopes before?"
		public static let line = "In Veritas you give the money you have right now a place to go, envelope by envelope, until there's nothing left to place."
		public static let experiencedTitle = "Yes, it's familiar"
		public static let experiencedLine = "Skip the lesson"
		public static let someTitle = "A little"
		public static let someLine = "A one-minute lesson"
		public static let newTitle = "No, it's new"
		public static let newLine = "A one-minute lesson"
	}

	public enum Lesson {
		public static let title = "Here's a paycheck. Drag it into the envelopes."
		public static let line = "Drop it on an envelope to fill it, and keep going until nothing is left."
		public static let clickNote = "You can also click an envelope."
		public static let openEnvelopeNote = "Vacation gets what's left, so fill the others first."
		public static let doneTitle = "That's the whole idea."
		public static let doneLine = "Each time income arrives, you place it until To Budget is $0. Savings and loan payments get envelopes too, and spending comes out of the envelope you pick."
		public static let overspendLine = "If you spend more than an envelope holds, the difference comes out of next month's To Budget."
		public static let skip = "Skip the lesson"
		public static let next = "Set up your budget"
		public static let toBudget = "To Budget"
		public static let oneLeft = "One envelope left."
		public static let sample = "A sample paycheck, not your money."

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
		public static let title = "Name your budget"
		public static let line = "The name shows in the sidebar and in Finder."
		public static let currency = "Currency"
		public static let namePlaceholder = "Budget name"
	}

	public enum Income {
		public static let title = "How much lands in your account from a typical paycheck?"
		public static let line = "The deposit your bank shows, after taxes and other deductions. We add it to Bills as an expected paycheck, and it reaches To Budget when you mark it paid."
		public static let cadence = "How often?"
		public static let amountLabel = "Take-home pay"
		public static let variesLine = "With pay that varies, there's no date to expect it on, so we leave it out of Bills."
		public static let notOneAmount = "Enter one amount more than zero."

		public static func cannotRead(_ text: String) -> String { "Can't read \(text) as an amount." }

		public static let nextPayday = "When's the next payday?"
		public static let nextPaydayLine = "The day the money reaches your account. Skip it and we start the bill from a guess you can change in Bills."
		public static let picksNextPayday = "Pick the date"
		public static let cannotCheckPayday = "Can't check that date. Pick another one."

		/// BL-5 rule 17: why a 29th or 30th became the last day, the shown date,
		/// why it moved for a weekend, and the days it repeats on.
		public static func payday(_ dates: PaycheckDates, cadence: DepositCadence) -> String {
			let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
			let picked = CivilDate.date(dates.start)
			let firstPayday = CivilDate.date(dates.first)
			let shown = CivilDate.date(dates.shown)
			let due = shown.map { $0.formatted(style) } ?? dates.shown
			let movedToLastDay = dates.first != dates.start
			let lastDay: String? = if movedToLastDay, let picked {
				lastDayInstead(of: Calendar(identifier: .gregorian).component(.day, from: picked))
			} else {
				nil
			}
			let first = if dates.first != dates.shown, let firstPayday {
				movedToLastDay
					? "\(firstPayday.formatted(style)) is a weekend day, so the bill is due the Friday before, \(due)."
					: "\(firstPayday.formatted(.dateTime.weekday(.wide))) is a weekend day, so the bill is due the Friday before, \(due)."
			} else {
				"The bill is first due \(due)."
			}
			let then = switch cadence {
			case .weekly: "Then every week."
			case .everyTwoWeeks: "Then every two weeks."
			default: "Then on \(days(dates.days)) of each month."
			}
			return [lastDay, first, then].compactMap(\.self).joined(separator: " ")
		}

		static func lastDayInstead(of day: Int) -> String {
			let sometimes = day == 29 ? "the 30th or 31st" : "the 31st"
			return "Not every month has a \(ordinal(day)), so we use the last day of each month, which is sometimes \(sometimes)."
		}

		/// "the 5th and the 20th", "the 15th and the last day".
		public static func days(_ days: [Int8]) -> String {
			days.map { $0 == -1 ? "the last day" : "the \(ordinal(Int($0)))" }.joined(separator: " and ")
		}

		static func ordinal(_ day: Int) -> String {
			let suffix = switch (day % 10, day % 100) {
			case (_, 11...13): "th"
			case (1, _): "st"
			case (2, _): "nd"
			case (3, _): "rd"
			default: "th"
			}
			return "\(day)\(suffix)"
		}
	}

	public enum PaycheckSavings {
		public static let title = "Does your paycheck go into either of these?"
		public static let line = "We add an off-budget account for each one you pick, so what goes in counts as savings."
		public static let retirementTitle = "A 401(k)"
		public static let retirementLine = "Retirement savings"
		public static let healthSavingsTitle = "An HSA"
		public static let healthSavingsLine = "Health savings"
	}

	public enum BankFile {
		public static let title = "Bring in your bank file."
		public static let line = "A QIF or OFX file from your bank. You see what's in it before anything is added."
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
		public static let line = "The first time you open or save a budget each day, we copy it to a folder you choose."
		public static let suggestion = "~/Documents/Veritas Backups"
		public static let choose = "Choose folder…"
		public static let skip = "Skip for now"
		public static let panelPrompt = "Use as Backup Folder"
		public static let panelMessage = "Choose where Veritas keeps backups. Veritas Backups in Documents is a good place."

		public static func chosen(_ path: String) -> String { "Backups go to \(path)." }
	}

	public enum Accounts {
		public static let title = "Which accounts do you use?"
		public static let line = "Enter today's balance for each one. For a card or a loan, enter what you owe."
		public static let add = "Add another account"
		public static let owedPlaceholder = "Amount owed"
		public static let balancePlaceholder = "Balance"
	}

	public enum Envelopes {
		public static let title = "Pick some envelopes to start with."
		public static let line = "We started you with the usual envelopes. Click any to add or remove it."
		public static let addOwn = "Add your own"
		public static let ownPlaceholder = "Envelope name"
	}

	public enum Assign {
		public static let title = "Now place your money in envelopes."
		public static let overLine = "You've assigned more than you have. Lower an envelope until To Budget is back to zero."

		public static func line(zero: String) -> String { "Fill the envelopes until To Budget reads \(zero)." }
		public static let open = "Open your budget"
		public static let later = "Assign it later"
		public static let toBudget = "To Budget"
		public static let nextPaycheck = "Income you add later lands in To Budget, and you place it the same way."

		public static func fillRest(into name: String) -> String { "Put the rest in \(name)" }
		public static func assigned(_ month: String) -> String { "\(month) is assigned." }
	}

	public enum Ready {
		public static let title = "Your budget is ready."
		public static let open = "Open your budget"

		public static func line(toBudget: String, month: String, isAssigned: Bool, isOver: Bool = false) -> String {
			if isOver { return "\(month) is overbudgeted by \(toBudget)." }
			return isAssigned ? "\(month) is assigned." : "\(month) has \(toBudget) left to assign."
		}
	}

	/// The live preview beside each question.
	public enum Preview {
		public static let budget = "Budget"
		public static let toBudget = "To Budget"
		public static let expected = "Expected"
		public static let retirement = "401(k)"
		public static let healthSavings = "HSA"
		public static let noEnvelopes = "Envelopes you pick show here."
		public static let label = "A preview of your budget"

		public static func paycheck(_ amount: String, every cadence: DepositCadence) -> String {
			"Paycheck, about \(amount) \(cadence.phrase)"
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
