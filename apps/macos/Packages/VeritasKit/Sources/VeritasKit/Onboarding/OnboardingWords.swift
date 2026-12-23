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
		public static let start = "Let's Start"
		public static let returnHint = "or press Return"
	}

	public enum Source {
		public static let title = "Are you bringing a budget from another app?"
		public static let line = "Actual and YNAB budgets come across with their accounts, envelopes and history, and a bank file brings in its transactions."
		public static let actualTitle = "Actual Budget"
		public static let actualLine = "The .zip from Export data"
		public static let ynabTitle = "YNAB"
		public static let ynabLine = "The CSV export from your plan"
		public static let bankFileTitle = "Bank file"
		public static let bankFileLine = "OFX, QFX or QIF from your bank"
		public static let freshTitle = "Starting fresh"
		public static let freshLine = "From today's balances"
	}

	public enum Import {
		public static let title = "Your Actual export"
		public static let line = "In Actual, Settings › Export data saves your whole budget as a .zip."
		public static let dropTitle = "Drag the .zip here"
		public static let choose = "Choose a File…"
		public static let ynabTitle = "Your YNAB export"
		public static let ynabLine = "We can read the .zip YNAB gives you, or the two CSV files inside it."
		public static let ynabDropTitle = "Drag the .zip or its two CSV files here"
		public static let ynabChoose = "Choose Files…"
		public static let working = "Reading your budget…"
		public static let foundTitle = "Does this match your old budget?"
		public static let foundLine = "We counted these in the file you chose."
		public static let confirm = "That Looks Right"
		public static let another = "Choose a Different File"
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
		public static let someLine = "A one-minute lesson and a few hints"
		public static let newTitle = "No, it's new"
		public static let newLine = "A one-minute lesson and more help on screen"
	}

	public enum Lesson {
		public static let title = "Where would you put this paycheck?"
		public static let line = "Drop it on an envelope or click one to fill it, and keep going until nothing is left."
		public static let openEnvelopeNote = "Vacation gets what's left, so fill the others first."
		public static let doneTitle = "That's the whole idea."
		public static let doneLine = "Each time income arrives, you place it until nothing is left in To Budget. Savings and loan payments get envelopes too, and spending comes out of the envelope you pick."
		public static let overspendLine = "If you spend more than an envelope holds, the difference comes out of next month's To Budget."
		public static let skip = "Skip the Lesson"
		public static let next = "Set Up Your Budget"
		public static let toBudget = "To Budget"
		public static let oneLeft = "One envelope left."
		public static let sample = "A sample paycheck."

		public static func note(placedInto id: PaycheckLesson.Envelope.ID) -> String? {
			switch id {
			case "rent": "Rent is set aside for the month."
			case "groceries": "Groceries are set aside for the month."
			case "student-loan": "The loan payment is set aside before it's due."
			case "fun": "Fun money is part of the plan."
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
		public static let line = "It's the deposit your bank shows, after taxes and other deductions. We add it to Bills as an expected paycheck, and it reaches To Budget when you mark it Received."
		public static let cadence = "How often?"
		public static let amountLabel = "Take-home pay"
		public static let variesLine = "With pay that varies, there's no date to expect it on, so we leave it out of Bills."
		public static let notOneAmount = "Enter an amount more than zero, or leave this blank."

		public static func cannotRead(_ text: String) -> String { "We can't read \"\(text)\" as an amount." }

		public static let nextPayday = "When's the next payday?"
		public static let nextPaydayLine = "Pick the day the money reaches your account, or leave this off and we'll choose a date for the bill."
		public static let picksNextPayday = "Pick the date"
		public static let cannotCheckPayday = "We couldn't check that date. Try a different one."

		/// BL-5 rule 17, in Fred's words: why a 29th or 30th became the last
		/// day, why the first payday moved for a weekend, and when it repeats.
		public static func payday(_ dates: PaycheckDates, cadence: DepositCadence) -> String {
			let weekdayAndDay = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
			let monthAndDay = Date.FormatStyle.dateTime.month(.wide).day()
			let picked = CivilDate.date(dates.start)
			let firstPayday = CivilDate.date(dates.first)
			let shown = CivilDate.date(dates.shown)
			let lastDay: String? = if dates.first != dates.start, let picked {
				lastDayInstead(of: Calendar(identifier: .gregorian).component(.day, from: picked))
			} else {
				nil
			}
			let movedForWeekend = dates.first != dates.shown
			let weekend: String? = if movedForWeekend, let firstPayday, let shown {
				"\(firstPayday.formatted(monthAndDay)) is a \(firstPayday.formatted(.dateTime.weekday(.wide))), so the bill is due the Friday before, \(shown.formatted(monthAndDay))."
			} else {
				nil
			}
			let then = switch cadence {
			case .weekly: movedForWeekend ? "then every week on the Friday before" : "then every week"
			case .everyTwoWeeks: movedForWeekend ? "then every two weeks on the Friday before" : "then every two weeks"
			default: movedForWeekend
				? "then on \(days(dates.days)) of each month, or the Friday before when that is a weekend"
				: "then on \(days(dates.days)) of each month"
			}
			let due = shown.map { $0.formatted(weekdayAndDay) } ?? dates.shown
			return [lastDay, weekend, "The bill is first due \(due), \(then)."].compactMap(\.self).joined(separator: " ")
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
		public static let title = "Does part of your paycheck go into either of these?"
		public static let line = "We add an off-budget account for each one you pick, so what goes in counts as savings."
		public static let retirementTitle = "A 401(k)"
		public static let retirementLine = "Retirement savings"
		public static let healthSavingsTitle = "An HSA"
		public static let healthSavingsLine = "Health savings"
	}

	public enum BankFile {
		public static let title = "Your bank file"
		public static let line = "Choose the OFX, QFX or QIF file you downloaded from your bank, and you'll go through its transactions before we add any."
		public static let account = "Add it to"
		public static let choose = "Choose a File…"
		public static let chooseAnother = "Choose a Different File"
		public static let csvElsewhere = "Setup takes OFX, QFX and QIF files. Once you're set up, you can bring in a CSV from File › Import › Bank File (OFX, QFX, QIF)… while its account is open."

		public static func added(_ count: Int, into account: String) -> String {
			count == 1 ? "Added 1 transaction to \(account)." : "Added \(count) transactions to \(account)."
		}
	}

	public enum Backups {
		public static let title = "Where should backups go?"
		public static let line = "The first time you open or save a budget each day, we copy it to a folder you choose."
		public static let suggestion = "~/Documents/Veritas Backups"
		public static let choose = "Choose Folder…"
		public static let skip = "Skip for Now"
		public static let panelPrompt = "Use as Backup Folder"
		public static let panelMessage = "Choose a folder for backups, like Veritas Backups in your Documents folder."

		public static func chosen(_ path: String) -> String { "Backups go to \(path)." }
	}

	public enum Accounts {
		public static let title = "Which accounts do you use?"
		public static let line = "Enter today's balance for each one, or what you owe on a card or a loan."
		public static let add = "Add Another Account"
		public static let owedPlaceholder = "Amount owed"
		public static let balancePlaceholder = "Balance"
	}

	public enum Envelopes {
		public static let title = "Which envelopes do you need?"
		public static let line = "We started you with the usual envelopes. Click any to add or remove it."
		public static let addOwn = "Add Envelope"
		public static let ownPlaceholder = "Envelope name"
	}

	public enum Assign {
		public static let title = "This month's envelopes"
		public static let overLine = "You've assigned more than you have. Lower an envelope until To Budget is back to zero."

		public static func line(zero: String) -> String { "Fill the envelopes until To Budget reads \(zero)." }
		public static let open = "Open Your Budget"
		public static let later = "Assign It Later"
		public static let toBudget = "To Budget"
		public static let nextPaycheck = "Income you add later lands in To Budget, and you place it the same way."

		public static func fillRest(into name: String) -> String { "Put the Rest in \(name)" }
		public static func assigned(_ month: String) -> String { "\(month) is assigned." }
	}

	public enum Ready {
		public static let title = "Your budget is ready."
		public static let open = "Open Your Budget"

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
		public static let budgetChanged = "Another budget opened while you were setting this one up. Close this and start again from File › New Budget."
	}

	public enum Nudge {
		public static let line = "This month's money isn't assigned yet."
		public static let action = "Assign It"
	}
}
