import Foundation
import VeritasCore

extension WalletCard: Identifiable {
	/// GC-7.6: a gift or transit card with no rows at all is deleted instead of put away.
	public var isDeletedWhenPutAway: Bool { (kind == .gift || kind == .transit) && account != nil && canRemove }
}

/// The name, figure and captions on one card's face (docs/finance/wallet.md, WAL-2.1).
/// The core gives every figure; this only chooses the words beside it.
public struct WalletCardWords: Equatable, Sendable {
	public let name: String
	public let caption: String?
	public let captionWarns: Bool
	/// A date about to pass, or passed, that another caption took the place of.
	public let displacedDate: String?
	/// `nil` for a transit card counted when it's loaded, which has no balance.
	public let figure: String?
	public let figureWord: String?
	public let spoken: String

	/// `others` are the names of the other cards on this card's account.
	public init(_ card: WalletCard, sharingWith others: [String], format: MoneyFormat, today: String = WorkspaceModel.today()) {
		let line = Self.caption(card, sharingWith: others, today: today)
		let date = card.putAway == nil ? Self.expiryLine(card, today: today)?.text : nil
		name = card.name
		caption = line?.text
		captionWarns = line?.warns ?? false
		displacedDate = date == line?.text ? nil : date
		if let account = card.account {
			(figure, figureWord) = Self.figure(card, account, format: format)
		} else {
			(figure, figureWord) = (nil, nil)
		}
		spoken = [card.name, WalletWords.kind(card.kind), [figure, figureWord].compactMap(\.self).joined(separator: " "), line?.spoken ?? line?.text, displacedDate]
			.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
	}

	private static func figure(_ card: WalletCard, _ account: WalletCardAccount, format: MoneyFormat) -> (String, String) {
		let size = format.amount(Int64(clamping: account.balance.magnitude))
		return switch card.kind {
		case .gift, .transit: account.balance < 0 ? (size, WalletWords.short) : (size, WalletWords.left)
		case .credit:
			account.balance < 0 ? (size, WalletWords.owed) : (size, account.balance > 0 ? WalletWords.credit : WalletWords.nothingOwed)
		case .debit:
			(format.amount(account.balance), account.shared ? WalletWords.sharedInAccount(account.name) : WalletWords.inAccount(account.name))
		}
	}

	private struct Line {
		let text: String
		var spoken: String?
		var warns = false
	}

	private static func caption(_ card: WalletCard, sharingWith others: [String], today: String) -> Line? {
		if let putAway = card.putAway {
			if putAway.withMoney { return Line(text: (card.account?.balance ?? 0) < 0 ? WalletWords.closedShort : WalletWords.closedWithMoney) }
			return Line(text: putAway.on.map { WalletWords.usedUpOn(day($0, today: today)) } ?? WalletWords.closedInActual)
		}
		// What explains the figure, or having none, comes before the card's date (WAL-2.1).
		if card.kind == .credit, let other = others.first {
			let names = others.count == 1 && other != card.name
			return Line(text: names ? WalletWords.oneBalance(with: other) : WalletWords.oneBalance(withOthers: others.count))
		}
		if card.kind == .transit, card.account == nil { return Line(text: WalletWords.countedWhenLoaded) }
		if let line = expiryLine(card, today: today) { return line }
		switch card.kind {
		case .gift:
			if let used = card.account?.lastSpent { return Line(text: WalletWords.lastUsed(day(used, today: today))) }
			return card.account?.firstRow.map { Line(text: WalletWords.added(day($0, today: today))) }
		case .transit:
			return card.account?.latestRow.map { Line(text: WalletWords.asOf(day($0, today: today))) }
		case .credit, .debit:
			return card.print.lastFour.map { Line(text: WalletWords.lastFour($0), spoken: WalletWords.spokenLastFour($0)) }
		}
	}

	private static func expiryLine(_ card: WalletCard, today: String) -> Line? {
		guard let expiry = card.expiry else { return nil }
		return switch card.expiryState {
		case .soon: Line(text: WalletWords.runsOut(expiryText(expiry, today: today)), warns: true)
		case .passed: Line(text: WalletWords.datePassed(expiryText(expiry, today: today)), warns: true)
		case .none: nil
		}
	}

	/// "Dec 24" this year, "Dec 24, 2025" otherwise.
	static func day(_ date: String, today: String) -> String {
		DatePreferences.text(civil: date, withYear: date.prefix(4) != today.prefix(4))
	}

	/// A card that names only a month keeps saying the month: "Aug 2028".
	public static func expiryText(_ expiry: String, today: String = WorkspaceModel.today()) -> String {
		guard expiry.count == 7, let first = CivilDate.date(expiry + "-01") else { return day(expiry, today: today) }
		return first.formatted(.dateTime.month(.abbreviated).year())
	}
}
