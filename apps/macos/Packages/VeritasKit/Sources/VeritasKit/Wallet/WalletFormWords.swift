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
		case .transit: "Metro Card"
		case .credit: "Everyday Rewards"
		case .debit: "Everyday Checking"
		}
	}
	public static let balance = "Balance"
	public static let moreOptions = "More Options"

	public static let whereItCameFrom = "Where it came from"
	public static let alreadyHadIt = "Already had it"
	public static let gift = "A gift"
	public static let employer = "From an employer"
	public static let promotion = "A promotion or bonus"
	public static let bought = "Bought it"
	public static let refund = "A refund or store credit"
	public static let rewards = "Rewards"

	public static let incomeEnvelope = "Income envelope"
	public static let paidFrom = "Paid from"
	public static let fee = "Fee"
	public static let feeEnvelope = "Fee envelope"
	public static let budgetFrom = "Budget from"
	public static let purchaseEnvelope = "Purchase's envelope"

	public static let setAsideIn = "Set aside in"
	public static let none = "None"
	/// The envelope the core makes for a first gift card, by the name it gives it.
	public static let giftCards = "Gift cards (new envelope)"
	public static let setAsideCaption = "Holds the budget for what's on the card, so To Budget can't give it to something else."
	public static let setAsideExistingCaption = "Holds the budget for money you add to the card from now on, so To Budget can't give it to something else."
	public static let setAsideNoneCaption = "The budget for what's on the card stays in To Budget."
	public static let budgetFollowsHelp = "When it's on, each purchase takes its budget from the card's envelope, up to what the envelope holds. When it's off, purchases take budget from their own envelopes, and only money added to the card is set aside."

	public static let account = "Account"
	public static let newAccount = "New Account…"
	public static func sharesBalance(_ account: String) -> String { "\(account) already has a card, so its cards will show one balance between them." }
	public static let lastFourDigits = "Last four digits"
	public static let nameOnCard = "Name on card"
	public static let onlyLastFour = "We keep only the last four digits, never the full number, security code or PIN."
	public static let pasteRefused = "Only the last four digits go here, so nothing was pasted."

	public static let creditValues = "An account with a value history can't have a credit card"
	public static let creditOffBudget = "Move it on budget to use it here"
	public static let creditLoanDetails = "Remove its loan details to use it here"
	public static let creditAssetType = "If this is a credit card, change its type to Credit card to use it here"
	public static let creditHoldsMoney = "If this is a credit card, set its type to Credit card to use it here, since its balance is above 0"
	public static let debitValues = "An account with a value history can't have a debit card"
	public static let debitLoanDetails = "If this isn't a loan, remove its loan details to use it here"
	public static let debitLiabilityType = "If this isn't a debt, change its type to Checking, Savings or Cash to use it here"
	public static let debitOwes = "If this isn't a debt, set its type to Checking, Savings or Cash to use it here, since its balance is below 0"
	public static func hasOtherKind(_ existing: CardKind) -> String { "It already has a \(WalletWords.kind(existing))" }

	public static let nameHasNumber = "Take out the digits, since 8 or more in a row could be a card number."
	public static func nameTaken(_ name: String) -> String { "Another account is already named \(name), so choose a different name." }
	public static func accountNameHasNumber(_ account: String) -> String { "\(account) has 8 or more digits in a row in its name, which could be a card number, so rename it before it becomes a card." }
	public static let renameAccount = "Rename Account…"

	public static let expiresMonth = "Month and year"
	public static let expiresDay = "Full date"
	public static let noDate = "No date"

	public static func envelopeMoves(_ amount: String, from: String, to: String) -> String { "Saving moves \(amount) of budget from \(from) to \(to) this month." }
	public static let envelopeMovesNothing = "Saving moves no budget, because there's nothing on the card."
	public static func envelopeHasNothing(_ from: String) -> String { "Saving moves no budget, because \(from) has none left to give." }

	public static let countTheMoney = "Count the money"
	public static let whenLoaded = "When you load it"
	public static let asYouRide = "As you ride"
	public static let whenLoadedCaption = "Each reload counts as spent in its envelope, and the card shows no balance."
	public static let asYouRideCaption = "The card keeps a balance, and you can record each ride or update the balance whenever you check the card."
	public static let countTheMoneyHelp = "Counting it when you load it is simple, and it can only be off by what's left on the card. Keeping a balance is right as of your last update, and rides you didn't record count as spent in the month you update."
	public static let reloadEnvelope = "Envelope for reloads"
	public static let reloadEnvelopeCaption = "Where each reload is counted as spent."

	public static let switchToRiding = "What does the card say?"
	public static func switchToRidingSummary(_ amount: String, envelope: String) -> String {
		"Saving puts \(amount) on the card today and takes it off this month's spending in \(envelope), because it was counted as spent when you loaded it."
	}
	public static let switchToRidingEmpty = "Saving starts the card at 0."
	public static let switchToRidingOlderMoney = "If all the money on this card was loaded before your budget began, remove the card instead and add it again with As you ride and Already had it, so it isn't taken off this month's spending. Removing it loses any number or PIN saved on it."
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
	public static let pictureStaysHere = "This picture isn't encrypted. It stays in the budget and its .veritas backups, and every export leaves it out."
	public static let pictureGoesAlong = "This picture isn't encrypted, and Actual and JSON exports include it, so use one that doesn't show the full card number."

	// MARK: Number and PIN

	public static let show = "Show"
	public static let hide = "Hide"
	public static let copy = "Copy"
	public static let replace = "Replace…"
	public static let erase = "Erase"
	public static let copyNumber = "Copy Number"
	public static let copyPIN = "Copy PIN"
	public static func copied(pin: Bool) -> String { "Copied the \(pin ? "PIN" : "number"), which clears from the clipboard after a minute" }
	public static func spokenHidden(_ label: String) -> String { "\(label), hidden" }
	public static let spokenShown = "Shown"
	public static let locked = "Locked card details"
	public static let detailDamaged = "This can't be read, because it was changed outside Veritas or came from another card. Replace it, or erase it."
	public static func eraseTitle(number: Bool, pin: Bool) -> String {
		switch (number, pin) {
		case (true, false): "Erase the number?"
		case (false, true): "Erase the PIN?"
		default: "Erase the number and PIN?"
		}
	}
	public static let eraseMessage = "Older backups and snapshots of this budget still hold what you erase, encrypted."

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
	public static let changeMessage = "Numbers and PINs in copies of this budget made before now, such as backups, still unlock with the old password."
	public static let changeButton = "Change Password"

	public static func forgotTitle(_ cards: Int) -> String { cards == 1 ? "Erase the number and PIN on 1 card?" : "Erase the numbers and PINs on \(cards) cards?" }
	public static let forgotMessage = "This can't be undone. You can set a new password afterward, and pictures, balances and history stay. Older backups still hold the numbers and PINs, encrypted with the old password."
	public static let forgotButton = "Erase and Start Over"

	public static let tooShort = "Use at least 8 characters."
	public static let noMatch = "These passwords don't match."
	public static let wrongPassword = "That isn't the card password."
	public static let passwordChanged = "The card password just changed. Enter the new one."
	public static let tooLong = "That's too long to save. Use something shorter."
	public static let noMemory = "There isn't enough free memory to check the password. Quit an app you aren't using and try again."
	public static let passwordDamaged = "The password can't be checked because that part of the budget is damaged, so no password will open these numbers and PINs. Erasing them lets you set a new password, and changes no balance."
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
	public static let amount = "Amount"
	public static let date = "Date"
	public static let envelope = "Envelope"

	public static func fromCardEnvelope(_ amount: String, _ envelope: String) -> String { "\(amount) of its budget comes from \(envelope)" }
	public static func short(_ amount: String) -> String { "The card is \(amount) short for this." }
	public static func payTheRest(_ amount: String) -> String { "Pay the other \(amount) with" }

	public static func purchaseSummary(_ amount: String, envelope: String, moved: String?, from: String) -> String {
		guard let moved else { return "Saving records \(amount) in \(envelope), and no budget moves." }
		return "Saving records \(amount) in \(envelope) and moves \(moved) of budget there from \(from)."
	}
	public static func splitPurchaseSummary(onCard: String, card: String, rest: String, account: String, envelope: String, moved: String?, from: String) -> String {
		guard let moved else { return "Saving records \(onCard) on \(card) and \(rest) on \(account), both in \(envelope), and no budget moves." }
		return "Saving records \(onCard) on \(card) and \(rest) on \(account), both in \(envelope), and moves \(moved) of budget there from \(from)."
	}

	public static func loadSummary(_ amount: String, card: String, moved: String?, from: String, to: String) -> String {
		guard let moved else { return "Saving adds \(amount) to \(card), and no budget moves." }
		return "Saving adds \(amount) to \(card) and moves \(moved) of budget from \(from) to \(to)."
	}
	public static func boughtSummary(_ amount: String, from account: String, card: String, fee: (amount: String, envelope: String)?, budget: (amount: String, from: String, to: String)?) -> String {
		let parts = [
			"moves \(amount) from \(account) to \(card)",
			fee.map { "records the \($0.amount) fee in \($0.envelope)" },
			budget.map { "moves \($0.amount) of budget from \($0.from) to \($0.to)" },
		].compactMap(\.self)
		return "Saving " + parts.formatted(.list(type: .and)) + "."
	}
	public static func toBudgetBelowZero(_ amount: String) -> String { "This leaves To Budget \(amount) below 0." }
	public static func countedReloadSummary(_ amount: String, from account: String, envelope: String) -> String {
		"Saving counts \(amount) from \(account) as spent in \(envelope)."
	}

	public static let veritasHas = "Veritas has"
	public static let cardSays = "The card says"
	public static func balanceDown(_ difference: String, envelope: String, moved: (amount: String, from: String, to: String)?) -> String {
		guard let moved else { return "Saving records \(difference) spent in \(envelope) today." }
		return "Saving records \(difference) spent in \(envelope) today and moves \(moved.amount) of budget from \(moved.from) to \(moved.to)."
	}
	public static func balanceUp(_ difference: String, envelope: String, moved: (amount: String, from: String, to: String)?) -> String {
		guard let moved else { return "Saving records \(difference) back in \(envelope) today, which lowers what you've spent there." }
		return "Saving records \(difference) back in \(envelope) today, which lowers what you've spent there, and moves \(moved.amount) of budget from \(moved.from) to \(moved.to)."
	}
	public static let balanceMatches = "They match, so there's nothing to record."
	public static let pickDifferenceEnvelope = "Choose the envelope for the difference."
	public static func loadedInstead(_ kind: CardKind) -> String {
		kind == .transit ? "Money you loaded onto the card goes in with Reload, not here." : "Money you loaded onto the card goes in with Add Money, not here."
	}

	public static func putAwayLeft(_ name: String, amount: String) -> String {
		"\(name) still has \(amount) on it. Spend it or move it first, or update the balance to 0 if the card is empty."
	}
	public static func putAwayShort(_ name: String, amount: String) -> String {
		"\(name) is \(amount) short. Record the other money that paid for it first, or, if the shortfall is a mistake, update the balance to 0."
	}
	public static func alsoErase(number: Bool, pin: Bool) -> String {
		switch (number, pin) {
		case (true, false): "Also erase the number"
		case (false, true): "Also erase the PIN"
		default: "Also erase the number and PIN"
		}
	}

	public static let usedAll = "You used all of it."

	// MARK: A card that left the Wallet

	public static func leftWallet(_ card: String, account: String, kind: CardKind) -> String {
		"\(card) left the Wallet, since \(account) can't have a \(WalletWords.kind(kind)) now"
	}
	public static func leftWallet(count: Int, account: String) -> String {
		"\(count) cards left the Wallet, since \(account) can't have them now"
	}

	// MARK: Card details

	public static let done = "Done"
}
