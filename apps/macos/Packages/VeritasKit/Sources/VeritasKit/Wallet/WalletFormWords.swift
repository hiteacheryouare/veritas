import Foundation
import VeritasCore

/// Everything the Wallet's dialogs say (docs/finance/wallet.md, design/layouts.md §22,
/// design/components.md "Card design picker", "Use a picture" and "Private details").
public enum WalletFormWords {
	// MARK: Add a card and Edit Card

	public static let addTitle = "Add a card"
	public static func editTitle(_ name: String) -> String { "Edit \(name)" }
	public static func makeCardTitle(_ account: String, _ kind: CardKind) -> String { "Make \(account) a \(WalletWords.kind(kind))" }
	public static let makeGiftCard = "Make It a Gift Card…"
	public static let makeTransitCard = "Make It a Transit Card…"
	public static let saveButton = "Save"
	public static func makeCardButton(_ kind: CardKind) -> String { kind == .transit ? "Make It a Transit Card" : "Make It a Gift Card" }
	public static func added(_ name: String) -> String { "Added \(name)" }
	public static func saved(_ name: String) -> String { "Saved \(name)" }

	public static func kindChoice(_ kind: CardKind) -> String {
		switch kind {
		case .gift: "Gift"
		case .credit: "Credit"
		case .debit: "Debit"
		case .transit: "Transit"
		}
	}

	public static let name = "Name"
	public static func namePlaceholder(_ kind: CardKind) -> String {
		switch kind {
		case .gift: "Corner Coffee"
		case .transit: "Commuter Card"
		case .credit: "Everyday Rewards"
		case .debit: "Everyday Checking"
		}
	}
	public static let balance = "Balance"
	public static let moreOptions = "More Options"

	public static let whereItCameFrom = "Where it came from"
	public static let chooseSource = "Choose one"
	public static let alreadyHadIt = "Already had it"
	public static let gift = "A gift"
	public static let employer = "From an employer"
	public static let promotion = "A promotion or bonus"
	public static let bought = "Your own money"
	public static let refund = "A refund or store credit"
	public static let rewards = "Rewards"

	public static let incomeEnvelope = "Income envelope"
	public static let paidFrom = "Paid from"
	public static let fee = "Fee"
	public static let feeEnvelope = "Fee envelope"
	public static let budgetFrom = "Budget from"
	public static let purchaseEnvelope = "Spent from"

	public static let setAsideIn = "Set aside in"
	public static let none = "None"
	/// The envelope the core makes for a first gift card, by the name it gives it.
	public static let giftCards = "Gift cards (new envelope)"
	public static let setAsideHelp = "The envelope that holds the budget for what's on the card, so To Budget can't give it to something else."
	public static let setAsideExistingCaption = "Only money you add from now on is set aside."
	public static let setAsideNoneCaption = "The budget for what's on the card stays in To Budget."
	public static let budgetFollowsHelp = "When it's on, each purchase takes its budget from the card's envelope, up to what the envelope holds. When it's off, purchases take budget from their own envelopes, and only money added to the card is set aside."

	public static let account = "Account"
	public static let newAccount = "New Account…"
	public static func sharesBalance(_ account: String) -> String { "\(account) already has a card, so its cards will show one balance between them." }
	public static let lastFourDigits = "Last four digits"
	public static let nameOnCard = "Name on card"
	public static let pasteRefused = "Only the last four digits go here, so nothing was pasted."

	public static let creditValues = "An account with a value history can't have a credit card"
	public static let creditOffBudget = "Move it on budget to use it here"
	public static let creditLoanDetails = "Remove its loan details to use it here"
	public static let creditAssetType = "If this is a credit card, set its type to Credit card to use it here"
	public static let creditHoldsMoney = "Its balance is above 0, so if this is a credit card, set its type to Credit card to use it here"
	public static let debitValues = "An account with a value history can't have a debit card"
	public static let debitLoanDetails = "If this isn't a loan, remove its loan details to use it here"
	public static let debitLiabilityType = "If this isn't a debt, set its type to Checking, Savings or Cash to use it here"
	public static let debitOwes = "Its balance is below 0, so if this isn't a debt, set its type to Checking, Savings or Cash to use it here"
	public static func hasOtherKind(_ existing: CardKind) -> String { "It already has a \(WalletWords.kind(existing))" }

	public static let nameHasNumber = "8 or more digits in a row could be a card number, so take them out of the name."
	public static func nameTaken(_ name: String) -> String { "Another account is already named \(name), so choose a different name." }
	public static func accountNameHasNumber(_ account: String) -> String { "\(account) has 8 or more digits in a row in its name, which could be a card number, so rename it before it becomes a card." }
	public static let renameAccount = "Rename Account…"

	public static let expiresMonth = "Month and year"
	public static let expiresDay = "Full date"
	public static let noDate = "No date"
	public static let chooseMonth = "Month"
	public static let chooseYear = "Year"
	public static let chooseDay = "Day"

	public static func envelopeMoves(_ amount: String, from: String, to: String) -> String { "Saving moves \(amount) of budget from \(from) to \(to) this month." }

	public static let countTheMoney = "Count the money"
	public static let whenLoaded = "When you load it"
	public static let asYouRide = "As you ride"
	public static let countTheMoneyHelp = "When you load it counts each reload as spent, so it's never off by more than what's left on the card. As you ride keeps a balance that's right as of your last update, and rides you didn't record count as spent in the month you update."
	public static let reloadEnvelope = "Envelope for reloads"

	public static let switchToRiding = "What does the card say?"
	public static func switchToRidingSummary(_ amount: String, envelope: String) -> String {
		"Saving puts \(amount) on the card today and takes it off this month's spending in \(envelope), because it was counted as spent when you loaded it."
	}
	public static let switchToRidingEmpty = "Saving starts the card at 0."
	public static let switchToRidingOlderMoney = "If all its money was loaded before your budget began, remove the card and add it again with As you ride and Already had it, so that money doesn't come off this month's spending. Removing it erases any saved number or PIN."
	public static func switchToLoadingSummary(_ amount: String, envelope: String) -> String {
		"Saving counts the \(amount) left on the card as spent today in \(envelope), and the card stops showing a balance."
	}
	public static func switchToLoadingShortSummary(_ amount: String, envelope: String) -> String {
		"Saving brings the card up to 0, which lowers this month's spending in \(envelope) by \(amount), and the card stops showing a balance."
	}
	public static let switchToLoadingEmpty = "Saving makes each reload count as spent, and the card stops showing a balance."

	// MARK: Design picker and picture

	public static let pickerTitle = "Choose a design"
	public static let searchDesigns = "Search designs"
	public static let noDesigns = "No designs match your search"
	public static let usePicture = "Use a Picture…"
	public static let useDesign = "Use This Design"
	public static let placeTitle = "Place your picture"
	public static let center = "Center"
	public static let zoom = "Zoom"
	public static let yourPicture = "Your picture"
	/// What VoiceOver calls the picture being placed.
	public static let stageSpoken = "Your picture behind the card"
	public static let usePictureButton = "Use Picture"
	public static let pictureNotRead = "We couldn't open that picture. Try another one."
	public static let pictureTooSmall = "That picture is too small for a card. Try a larger one."
	/// Why a picked picture can't go on a card.
	public static func pictureProblem(_ error: any Error) -> String {
		switch error {
		case IdentityImage.Failure.fileTooLarge, IdentityImage.Failure.dimensionsTooLarge, is PickedPicture.Missing: IconWords.problem(error)
		default: pictureNotRead
		}
	}
	public static func pictureNote(_ kind: CardKind) -> String { kind == .gift || kind == .transit ? pictureStaysHere : pictureGoesAlong }
	public static let pictureStaysHere = "Pictures aren't encrypted, so use one that doesn't show the card's number or PIN."
	public static let pictureGoesAlong = "Pictures aren't encrypted, and Actual and JSON exports include them, so use one that doesn't show the full card number."

	// MARK: Number and PIN

	public static let show = "Show"
	public static let hide = "Hide"
	public static let copy = "Copy"
	public static let replace = "Replace"
	public static let erase = "Erase…"
	public static let eraseConfirm = "Erase"
	public static let erasedOnSave = "Erased when you save"
	public static let newNumber = "New number"
	public static let newPIN = "New PIN"
	public static let copyNumber = "Copy Number"
	public static let copyPIN = "Copy PIN"
	public static func copied(pin: Bool) -> String { "Copied the \(pin ? "PIN" : "number"), which clears from the clipboard after a minute" }
	public static func spokenHidden(_ label: String) -> String { "\(label), hidden" }
	public static let spokenShown = "Shown"
	public static let locked = "Locked card details"
	public static let detailDamaged = "This can't be read, because it was changed outside Veritas or came from another card."
	public static func eraseTitle(number: Bool, pin: Bool) -> String {
		switch (number, pin) {
		case (true, false): "Erase the number?"
		case (false, true): "Erase the PIN?"
		default: "Erase the number and PIN?"
		}
	}
	public static let eraseMessage = "This erases it when you save, and Undo can bring it back only until you close the budget. Older backups and snapshots still hold it, encrypted."
	public static let keepSaved = "Keep Current"
	public static let optional = "Optional"

	// MARK: Card password

	public static let password = "Password"
	public static let passwordAgain = "Type it again"
	public static let currentPassword = "Current password"
	public static let newPassword = "New password"

	public static let setTitle = "Set a card password"
	public static let setMessage = "It locks the numbers and PINs on your gift and transit cards. Use at least 8 characters: a few words together work well and are easy to remember."
	public static let setWarning = "If you forget it, the numbers and PINs are gone, because we can't reset it or get them back."
	public static let setButton = "Set Password"

	public static let enterTitle = "Enter the card password"
	public static let unlock = "Unlock"
	public static let forgot = "Forgot the Password…"

	public static let changeTitle = "Change the card password"
	public static let changeMessage = "Older backups, snapshots and copies of this budget still open their numbers and PINs with the old password."
	public static let changeButton = "Change Password"

	public static func forgotTitle(_ cards: Int) -> String { cards == 1 ? "Erase the number and PIN on 1 card?" : "Erase the numbers and PINs on \(cards) cards?" }
	public static let forgotMessage = "This can't be undone. Pictures, balances and history stay, and you can set a new password afterward. Older backups and snapshots still hold the numbers and PINs, encrypted with the old password."
	public static let forgotButton = "Erase Numbers and PINs"

	public static let tooShort = "Use at least 8 characters."
	public static let noMatch = "These passwords don't match."
	public static let wrongPassword = "That isn't the card password."
	public static let passwordChanged = "The card password just changed. Enter the new one."
	public static let tooLong = "That's too long to save. Use something shorter."
	public static let noMemory = "There isn't enough free memory to check the password. Quit an app you aren't using and try again."
	public static let passwordDamaged = "The part of the budget that checks the password is damaged, so no password can open these numbers and PINs. Erasing them lets you set a new password and changes no balance."
	public static let newerVeritas = "A newer version of Veritas saved these numbers and PINs, so this one can't open them. Open the budget in the newer version, or erase them here."
	public static let eraseButton = "Erase Numbers and PINs…"

	// MARK: Money dialogs

	public static let card = "Card"
	public static let recordPurchaseTitle = "Record a purchase"
	public static let recordRideTitle = "Record a ride"
	public static let recordRide = "Record a Ride…"
	public static let addMoneyTitle = "Add money"
	public static let reloadTitle = "Reload"
	public static let updateBalanceTitle = "Update balance"
	/// The core's own words when the balance moved after the dialog opened.
	static let balanceChanged = "The card's balance changed after you opened this. Check the new balance and try again."
	public static let amount = "Amount"
	public static let date = "Date"
	public static let payee = "Payee"
	public static let notes = "Notes"
	public static let envelope = "Envelope"

	public static func short(_ amount: String) -> String { "The card is \(amount) short for this." }
	public static func payTheRest(_ amount: String) -> String { "Pay the other \(amount) with" }
	static func restChanged(_ amount: String, account: String) -> String {
		"The part \(account) pays is now \(amount), so we saved nothing. Press Save again to go ahead."
	}
	static func restGone(_ account: String) -> String { "\(account) no longer pays any of this, so we saved nothing. Press Save again to go ahead." }

	public typealias Move = (amount: String, from: String, to: String)

	private static func joined(_ items: [String]) -> String {
		guard let last = items.last, items.count > 1 else { return items.first ?? "" }
		let comma = items.contains { $0.contains(", ") || $0.contains(" and ") } ? "," : ""
		return items.dropLast().joined(separator: ", ") + "\(comma) and \(last)"
	}

	/// The money in one sentence, and the budget in the next.
	private static func saving(_ written: [String?], _ moved: [Move], month: String? = nil) -> String {
		let money = "Saving " + joined(written.compactMap(\.self)) + "."
		guard let first = moved.first else { return money }
		let budget = month.map { "of the budget for \($0)" } ?? "of budget"
		let moves = ["\(first.amount) \(budget) moves from \(first.from) to \(first.to)"] + moved.dropFirst().map { "\($0.amount) from \($0.from) to \($0.to)" }
		let earlier = moves.dropLast().joined(separator: ", ")
		return money + " " + (earlier.isEmpty ? "" : earlier + ", and ") + moves[moves.count - 1] + "."
	}

	/// What one account pays, and the envelopes it lands in, with `nil` for a part that has none.
	public struct Paid: Equatable {
		let amount: String
		let account: String?
		let envelopes: [String?]

		public init(_ amount: String, on account: String? = nil, in envelopes: [String?]) {
			self.amount = amount
			self.account = account
			self.envelopes = envelopes
		}

		fileprivate var paid: String { account.map { "\(amount) on \($0)" } ?? amount }
	}

	private static func filed(_ envelopes: [String?]) -> String {
		if envelopes.count > 1 { return "split between " + joined(envelopes.map { $0 ?? EnvelopeWords.uncategorized }) }
		return (envelopes.first ?? nil).map { "in \($0)" } ?? "as \(EnvelopeWords.uncategorized)"
	}

	public static func purchaseSummary(_ parts: [Paid], moved: [Move], month: String?) -> String {
		guard parts.count == 2, parts[0].envelopes == parts[1].envelopes else {
			return saving(["records " + joined(parts.map { "\($0.paid) \(filed($0.envelopes))" })], moved, month: month)
		}
		let together = parts[0].envelopes == [nil] ? EnvelopeWords.uncategorized : filed(parts[0].envelopes)
		return saving(["records \(parts[0].paid) and \(parts[1].paid), both \(together)"], moved, month: month)
	}

	public static func loadSummary(_ amount: String, card: String, moved: [Move], month: String?) -> String {
		saving(["adds \(amount) to \(card)"], moved, month: month)
	}
	public static func boughtSummary(_ amount: String, from account: String, card: String, fee: (amount: String, envelope: String)?, moved: [Move], month: String?) -> String {
		saving(["moves \(amount) from \(account) to \(card)", fee.map { "records the \($0.amount) fee in \($0.envelope)" }], moved, month: month)
	}
	/// A rule split the payment, so `onCard` of it reaches the card, or none does.
	public static func partlyBoughtSummary(
		_ amount: String, from account: String, card: String, onCard: String?, rest: String, envelopes: [String?], moved: [Move], month: String?
	) -> String {
		guard let onCard else { return saving(["records \(amount) from \(account) \(filed(envelopes)), and none of it goes on \(card)"], moved, month: month) }
		return saving(["moves \(amount) from \(account), puts \(onCard) of it on \(card) and records the other \(rest) \(filed(envelopes))"], moved, month: month)
	}
	/// A rule split the payment between the card, other accounts and envelopes. `onCard` is nil when none reaches the card.
	public static func sharedLoadSummary(
		_ amount: String, from account: String, card: String, onCard: String?, others: [(amount: String, account: String)], rest: String?, envelopes: [String?], moved: [Move], month: String?
	) -> String {
		let parts = [onCard.map { "\($0) on \(card)" }] + others.map { "\($0.amount) to \($0.account)" } + [rest.map { "\($0) \(filed(envelopes))" }]
		let none = onCard == nil ? ", and none of it goes on \(card)" : ""
		return saving(["moves \(amount) from \(account): \(joined(parts.compactMap(\.self)))\(none)"], moved, month: month)
	}
	public static func toBudgetBelowZero(_ amount: String, month: String?) -> String {
		guard let month else { return "That leaves To Budget at \(amount)." }
		return "That leaves To Budget at \(amount) in \(month)."
	}
	public static let amountNeeded = "Enter an amount above 0."
	static let sameBalance = "That's already the card's balance, so there's nothing to update."
	static let enterCardName = "Enter a name for the card. The one shown is only an example."
	static let chooseCardAccount = "Choose an account for the card."
	static let chooseWhereItCameFrom = "Choose an answer for Where it came from."
	static let choosePaidFrom = "Choose the account it was paid from."
	/// "Choose the day and year the card expires, or choose No date."
	static func finishExpiry(_ parts: [String]) -> String { "Choose the \(parts.joined(separator: " and ")) the card expires, or choose No date." }
	static let chooseBudgetFrom = "Choose where the budget comes from: an envelope or To Budget."
	public static func countedReloadSummary(_ amount: String, from account: String, envelopes: [String?], moved: [Move], month: String?) -> String {
		if envelopes == [nil] { return saving(["records \(amount) from \(account) as \(EnvelopeWords.uncategorized)"], moved, month: month) }
		return saving(["counts \(amount) from \(account) as spent\(envelopes.count > 1 ? "," : "") \(filed(envelopes))"], moved, month: month)
	}

	public static let recorded = "Recorded"
	public static let cardSays = "The card says"
	public static func balanceDown(_ difference: String, envelope: String, moved: [Move]) -> String {
		saving(["records \(difference) spent in \(envelope), dated today"], moved)
	}
	public static func balanceUp(_ difference: String, envelope: String, moved: [Move]) -> String {
		saving(["records \(difference) back in \(envelope), dated today"], moved)
	}
	public static let loadedInstead = "If you loaded money onto the card, record that instead, so it isn't counted as money back."

	public static func putAwayLeft(_ name: String, amount: String) -> String {
		"\(name) still has \(amount) on it. Spend it or move it first, or update the balance to 0 if the card is empty."
	}
	public static func putAwayShort(_ name: String, amount: String) -> String {
		"\(name) is \(amount) short. If you paid part of a purchase another way, take that part off the card's purchase and record it on the account that paid it. If a load isn't recorded yet, add it. Otherwise, update the balance to 0."
	}
	public static func alsoErase(number: Bool, pin: Bool) -> String {
		switch (number, pin) {
		case (true, false): "Also erase the number"
		case (false, true): "Also erase the PIN"
		default: "Also erase the number and PIN"
		}
	}

	public static let usedAll = "This card is empty."
	/// On the Wallet's page, where there are other cards.
	public static func usedAll(_ card: String) -> String { "\(card) is empty." }

	// MARK: Card details

	public static let done = "Done"
}
