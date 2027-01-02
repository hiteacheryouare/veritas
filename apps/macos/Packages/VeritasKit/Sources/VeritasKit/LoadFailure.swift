import Foundation
import VeritasCore

/// Why a page can't show its figures. The page says so in place of its content
/// (design/components.md, "When figures can't load") and offers to read them again.
public struct LoadFailure: Hashable, Sendable {
	/// What couldn't be shown.
	public enum Subject: String, CaseIterable, Sendable {
		case budget, accounts, account, combinedRegister, wallet, goals, rules, bills, automations, options
		case dashboard, card, report, netProfit, sankey, statements, tax, forecast, whatIfs, wrapped, transactions
	}

	public let title: String
	public let message: String
	/// The technical text Copy Details puts on the clipboard, with nothing of the person's in it.
	public let details: String
	/// How many times in a row it failed the same way.
	public let attempts: Int
	private let cause: String

	public init(_ error: any Error, loading subject: Subject, after previous: LoadFailure? = nil) {
		cause = Self.cause(error)
		title = LoadWords.title(subject)
		message = LoadWords.message(error)
		details = "\(subject.rawValue)\n\(cause)\n\(Self.versions)"
		attempts = previous?.cause == cause ? (previous?.attempts ?? 0) + 1 : 1
	}

	/// Something went wrong on our side, not in the file or the budget.
	public var offersReport: Bool {
		!["NotFound", "Storage", "Io"].contains { cause.hasPrefix($0) }
	}

	/// The second time, trying again alone isn't likely to help.
	public var pointsToBudgetCheck: Bool { attempts > 1 }

	private static func cause(_ error: any Error) -> String {
		guard let error = error as? FfiError else { return String(describing: type(of: error)) }
		return switch error {
		case .NotFound: "NotFound"
		case .Invalid(let message): "Invalid: \(redacted(message))"
		case .ReadOnly: "ReadOnly"
		case .UpgradeInActualFirst: "UpgradeInActualFirst"
		case .AuditFailed: "AuditFailed"
		case .NotAnActualBudget: "NotAnActualBudget"
		case .Storage(let message): "Storage: \(redacted(message))"
		case .Io(let message): "Io: \(redacted(message))"
		case .Overflow: "Overflow"
		case .Cancelled: "Cancelled"
		case .Internal(let message): "Internal: \(redacted(message))"
		}
	}

	/// Paths, anything quoted, numbers and capitalized words could each be the person's own.
	static func redacted(_ message: String) -> String {
		message
			.replacing("I/O", with: "i-o")
			.replacing(/["“'‘`][^"”'’`]*["”'’`]/, with: "…")
			.replacing(/~?\/.*/, with: "…")
			.replacing(/[-−]?\p{Sc}?\d[\d.,:-]*/, with: "#")
			.replacing(/(\s)\p{Lu}[\p{L}\p{M}'’&]*/) { "\($0.output.1)…" }
	}

	private static var versions: String {
		let info = Bundle.main.infoDictionary
		let version = info?["CFBundleShortVersionString"] as? String ?? "?"
		let build = info?["CFBundleVersion"] as? String ?? "?"
		let system = ProcessInfo.processInfo.operatingSystemVersion
		return "Veritas \(version) (\(build)), macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
	}
}

public enum LoadWords {
	static func title(_ subject: LoadFailure.Subject) -> String {
		switch subject {
		case .budget: "We can't show this budget"
		case .accounts: "We can't show your accounts"
		case .account: "We can't show this account"
		case .combinedRegister: "We can't show these transactions"
		case .wallet: "We can't show your cards"
		case .goals: "We can't show your goals"
		case .rules: "We can't show your rules"
		case .bills: "We can't show your bills and paychecks"
		case .automations: "We can't show your scheduled transactions"
		case .options: "We can't show these options"
		case .dashboard: "We can't show your reports"
		case .card: "We can't draw this card"
		case .report: "We can't show this report"
		case .netProfit: "We can't show net profit"
		case .sankey: "We can't show money flow"
		case .statements: "We can't show this statement"
		case .tax: "We can't show your tax summary"
		case .forecast: "We can't show your forecast"
		case .whatIfs: "We can't show your what-ifs"
		case .wrapped: "We can't show Wrapped"
		case .transactions: "We can't show these transactions"
		}
	}

	static func message(_ error: any Error) -> String {
		switch error as? FfiError {
		case .Storage, .Io: "We couldn't read this budget from this Mac's drive."
		case .NotFound: "Something on this page is no longer in the budget."
		default: "Something went wrong while loading this page."
		}
	}

	/// Part of a page couldn't be read; the rest shows.
	public static let partTitle = "Part of this page didn't load"
	public static let partMessage = "Some figures may be missing or out of date."
	public static let tryAgain = "Try Again"
	public static let copyDetails = "Copy Details"
	public static let copied = "Copied"
	/// After the same failure twice.
	public static let checkBudget = "The same thing happened again. Budget › Check Budget for Problems… may find the cause."
}
