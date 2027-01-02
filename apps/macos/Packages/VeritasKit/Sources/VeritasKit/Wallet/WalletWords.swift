import Foundation
import VeritasCore

/// Everything the Wallet says (docs/finance/wallet.md, design/layouts.md §22).
public enum WalletWords {
	public static let title = "Wallet"

	// MARK: The page

	public static let leftOnGiftCards = "Left on gift cards"
	public static let onTransitCards = "On transit cards"
	public static let owedOnCreditCards = "Owed on credit cards"
	public static let explainer = "What's on a gift card is money you already have, so an envelope can hold its budget until you spend the card."
	public static let addCard = "Add Card"
	public static let addCardMenu = "Add Card…"
	public static let usedUp = "Used up"
	public static let showUsedUp = "Show Used Up"
	public static let changePassword = "Change Card Password…"
	public static let lockDetails = "Lock Card Details"
	public static let emptyTitle = "Your cards go here"
	public static let emptyMessage = "Add the gift cards in your drawer, the transit card in your coat and the cards you pay with."

	public static func section(_ kind: CardKind) -> String {
		switch kind {
		case .gift: "Gift cards"
		case .credit: "Credit cards"
		case .debit: "Debit cards"
		case .transit: "Transit cards"
		}
	}

	/// One card's kind on its own, in ⌘K.
	static func kindTitle(_ kind: CardKind) -> String {
		switch kind {
		case .gift: "Gift card"
		case .credit: "Credit card"
		case .debit: "Debit card"
		case .transit: "Transit card"
		}
	}

	/// What VoiceOver calls one card.
	public static func kind(_ kind: CardKind) -> String {
		switch kind {
		case .gift: "gift card"
		case .credit: "credit card"
		case .debit: "debit card"
		case .transit: "transit card"
		}
	}

	// MARK: On a card

	static let left = "left"
	static let short = "short"
	static let owed = "owed"
	static let credit = "credit"
	static let nothingOwed = "nothing owed"
	static let countedWhenLoaded = "Counted as spent when loaded"

	static func lastUsed(_ date: String) -> String { "Last used \(date)" }
	static func added(_ date: String) -> String { "Added \(date)" }
	static func asOf(_ date: String) -> String { "As of \(date)" }
	static func usedUpOn(_ date: String) -> String { "Used up \(date)" }
	static let closedInActual = "Closed"
	static let closedWithMoney = "Closed with money on it"
	static let closedShort = "Closed while short"
	static func runsOut(_ date: String) -> String { "Expires \(date)" }
	static func datePassed(_ date: String) -> String { "Date passed \(date)" }
	static func oneBalance(with card: String) -> String { "Shares a balance with \(card)" }
	static func oneBalance(withOthers count: Int) -> String { "Shares a balance with \(count) other \(count == 1 ? "card" : "cards")" }
	static func inAccount(_ account: String) -> String { "in \(account)" }
	static func sharedInAccount(_ account: String) -> String { "shared in \(account)" }
	public static func lastFour(_ digits: String) -> String { "•••• \(digits)" }
	public static func spokenLastFour(_ digits: String) -> String { "ending in \(digits.map(String.init).joined(separator: " "))" }

	// MARK: A card's menu

	public static let more = "More for this card"
	public static let moveLeft = "Move Left"
	public static let moveRight = "Move Right"
	public static let putAway = "Put Away…"
	public static let bringBack = "Bring Back"
	public static let removeCard = "Remove Card"
	public static let removeConfirm = removeCard
	public static func removeTitle(_ name: String) -> String { "Remove \(name)?" }
	public static func removeMessage(number: Bool, pin: Bool) -> String {
		let saved = switch (number, pin) {
		case (true, false): "number"
		case (false, true): "PIN"
		default: "number and PIN"
		}
		let them = number != pin ? "it" : "them"
		return "This erases its \(saved), and Undo can bring \(them) back only until you close the budget. Older backups and snapshots still hold \(them), encrypted."
	}
	public static let deleteCard = "Delete Card…"
	public static func removed(_ name: String) -> String { "Removed \(name)" }
	public static func broughtBack(_ name: String) -> String { "Brought back \(name)" }
	static func broughtBack(count: Int) -> String { "Brought back \(count) cards" }
	/// A change to an account took its card with it (WAL-1.3b).
	static func leftTheWallet(_ name: String) -> String { "Removed \(name) from the Wallet" }
	static func leftTheWallet(count: Int) -> String { "Removed \(count) cards from the Wallet" }

	// MARK: Putting a card away

	public static let delete = "Delete Card"
	public static let putAwayConfirm = "Put Away"
	public static func putAwayTitle(_ name: String, deletes: Bool) -> String { deletes ? "Delete \(name)?" : "Put \(name) away?" }
	public static func putAwayMessage(deletes: Bool) -> String {
		deletes ? "It has no transactions, so this deletes it, along with any number or PIN saved on it." : "It moves from the sidebar to Used up on the Wallet page."
	}
	public static func didPutAway(_ name: String, deletes: Bool) -> String { deletes ? "Deleted \(name)" : "Put away \(name)" }

	// MARK: One card's page

	public static let leftOnThisCard = "Left on this card"
	public static let shortOnThisCard = "Short on this card"
	public static let onThisCard = "On this card"
	public static let number = "Number"
	public static let pin = "PIN"
	public static let expires = "Expires"
	public static let budgetFollows = "Budget follows purchases"
	public static let cleared = "Cleared"
	public static let uncleared = "Uncleared"
	public static let on = "On"
	public static let recordPurchase = "Record a Purchase…"
	public static let addMoney = "Add Money…"
	public static let reload = "Reload…"
	public static let updateBalance = "Update Balance…"
	public static let editCard = "Edit Card…"
	public static let changeDesign = "Change Design…"
	/// On a gift card with nothing left.
	public static let postmark = "SPENT"
	public static let turnOnLamp = "Turn On the Lamp"
	public static let turnOffLamp = "Turn Off the Lamp"
	/// What VoiceOver says when it goes off. When it goes on, it says what the lamp shows.
	public static let lampIsOff = "The lamp is off."
	public static func moreCards(_ count: Int) -> String { "\(count) More" }
	public static let searchThisCard = "Search this card"
	/// Fred's words (GC-8.2). It says nothing about the law.
	public static let datePassedNotice = "This card's date has passed. The money may not have expired. Check with the issuer."
	public static func datePassedNotice(_ date: String) -> String { "This card's date passed \(date)." }
	public static func runsOutNotice(_ date: String) -> String { "This card expires \(date)." }
	public static func putAwayNotice(_ date: String?) -> String {
		date.map { "You put this card away on \($0)." } ?? "This card was closed in Actual."
	}

	/// An envelope a row's budget came from that isn't in the budget any more.
	static let goneEnvelope = "a deleted envelope"
	static let deletedEnvelope = "Deleted envelope"
	static func noEnvelope(_ kind: CardKind) -> String {
		"Nothing is set aside, so \(kind == .transit ? "rides" : "purchases") take budget from their own envelopes"
	}
	static func followsNothing(_ kind: CardKind) -> String {
		"\(kind == .transit ? "Rides" : "Purchases") take budget from their own envelopes"
	}
	static let envelopeHidden = "Its envelope is hidden or archived, so new loads and purchases move no budget"

	/// The line under the figure, broken around the envelope's name, which is a link.
	public static func takesBudgetFrom(_ envelope: String, _ kind: CardKind) -> (before: String, link: String, after: String) {
		(kind == .transit ? "Rides take their budget from " : "Purchases take their budget from ", envelope, "")
	}

	/// What the budget did with a row on the card (GC-2.2).
	public static func setAside(amount: String, from: String, to: String, ofRow row: String?) -> String {
		guard let row else { return "\(amount) moved from \(from) to \(to)" }
		return "\(amount) of \(row) moved from \(from) to \(to)"
	}

	// MARK: Empty register

	public static let emptyRegisterTitle = "Nothing on this card yet"
	public static func emptyRegisterMessage(_ kind: CardKind) -> String {
		kind == .transit ? "Add what's on it, then record your rides." : "Add what's on it, then record what you buy."
	}
}
