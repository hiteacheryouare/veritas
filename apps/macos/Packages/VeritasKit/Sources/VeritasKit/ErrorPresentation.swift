import VeritasCore

public struct ErrorAlert: Hashable, Identifiable, Sendable {
	public let title: String
	public let message: String?
	public let offersRetry: Bool
	public let details: String?

	public var id: Self { self }

	public init(title: String, message: String? = nil, offersRetry: Bool = false, details: String? = nil) {
		self.title = title
		self.message = message
		self.offersRetry = offersRetry
		self.details = details
	}

	var withoutRetry: ErrorAlert { ErrorAlert(title: title, message: message, details: details) }
}

/// What was happening when an error arrived, so a Storage failure names it.
public enum Operation: Hashable, Sendable {
	case change
	/// Reading figures the page shows, which changes nothing.
	case read
	case open
	case creating
	case importing
	case importingYnab
	/// A new budget's first save, from the step that asks where it goes.
	case saving
	case export
	/// The check that adds auto-posted transactions and interest.
	case maintaining
}

/// What the app does with each error, as contracts/errors.md lays it out.
/// Alert titles have no closing period; messages are full sentences.
public enum ErrorPresentation: Hashable, Sendable {
	case nothing
	case refresh
	case inline(String)
	case readOnly(ReadOnlyKind)
	case integrityReport(violations: UInt64)
	case alert(ErrorAlert)

	/// `saved` says whether the person's last change is in the budget, when that's known.
	public init(_ error: any Error, during operation: Operation = .change, saved: Bool? = nil) {
		if let error = error as? DocumentError {
			switch error {
			case .refused(let message): self = .alert(ErrorAlert(title: DocumentWords.refusedTitle, message: message))
			case .io(let message): self = .alert(ErrorAlert(title: "There's a problem with a file or folder", message: message))
			case .copyOf, .earlierFileOf, .leasedElsewhere, .folderMismatch, .folderNeeded: self = .alert(ErrorAlert(title: error.message))
			case .renamedFileOnly: self = .alert(ErrorAlert(title: DocumentWords.renameUnfinishedTitle, message: error.message))
			}
			return
		}
		if let error = error as? CardDetailsError {
			if case .Budget(let inner) = error { self.init(inner, during: operation, saved: saved) } else { self = error.words.map { .inline($0) } ?? .refresh }
			return
		}
		guard let error = error as? FfiError else {
			self = .alert(Self.bug(details: String(describing: error), during: operation, saved: saved))
			return
		}
		switch error {
		case .NotFound:
			self = .refresh
		case .Invalid(let message):
			self = .inline(message)
		case .ReadOnly(let reason):
			self = .readOnly(reason)
		case .UpgradeInActualFirst(let required):
			self = .alert(ErrorAlert(
				title: "This budget needs a newer version of Actual",
				message: "Open it in Actual \(required) or newer, then export it again."
			))
		case .AuditFailed(let violations):
			self = .integrityReport(violations: violations)
		case .NotAnActualBudget(let message):
			let title = operation == .importingYnab ? "We can't read those files" : "That file isn't an Actual budget"
			self = .alert(ErrorAlert(title: title, message: Self.sentence(message)))
		case .Storage:
			self = .alert(Self.storage(during: operation))
		case .Io(let message):
			self = .alert(ErrorAlert(title: "There's a problem with a file or folder", message: Self.sentence(message)))
		case .Overflow:
			self = .inline("That amount is too large.")
		case .Cancelled:
			self = .nothing
		case .Internal(let message):
			self = .alert(Self.bug(details: message, during: operation, saved: saved))
		}
	}

	/// The core writes a reason as a clause; on its own it reads as a sentence.
	public static func sentence(_ reason: String) -> String {
		guard let first = reason.first else { return reason }
		let ended = reason.last.map { ".!?…".contains($0) } == true
		return first.uppercased() + reason.dropFirst() + (ended ? "" : ".")
	}

	/// The core's own words for an error, for a place that shows it beside the edit.
	public static func coreMessage(_ error: any Error) -> String {
		if let error = error as? DocumentError { return error.message }
		guard let error = error as? FfiError else { return String(describing: error) }
		switch error {
		case .NotFound(let entity, let id): return "That item no longer exists, so we couldn't change it."
		case .Invalid(let message), .NotAnActualBudget(let message), .Storage(let message), .Io(let message), .Internal(let message):
			return sentence(message)
		default:
			switch ErrorPresentation(error).withoutField {
			case .alert(let alert): return alert.title
			default: return String(describing: error)
			}
		}
	}

	/// Away from a field there is nowhere to show an inline message, so it becomes an alert.
	public var withoutField: ErrorPresentation {
		if case .inline(let message) = self {
			let title = message.hasSuffix(".") ? String(message.dropLast()) : message
			return .alert(ErrorAlert(title: title))
		}
		return self
	}

	/// The same for one problem each time it happens, whatever its details say.
	var kind: ErrorPresentation {
		if case .alert(let alert) = self { .alert(ErrorAlert(title: alert.title, message: alert.message)) } else { self }
	}

	static let keepsChanging = ErrorAlert(
		title: "We couldn't finish checking this",
		message: "The budget or what you entered changed each time we checked, so we stopped without changing anything. Try again in a moment."
	)

	private static func storage(during operation: Operation) -> ErrorAlert {
		switch operation {
		case .change:
			ErrorAlert(title: "We couldn't save that change", offersRetry: true)
		case .read:
			ErrorAlert(title: LoadWords.partTitle, message: LoadWords.partMessage, offersRetry: true)
		case .open:
			ErrorAlert(title: "We couldn't open this budget", offersRetry: true)
		case .creating:
			ErrorAlert(title: "We couldn't create the budget", offersRetry: true)
		case .importing, .importingYnab:
			ErrorAlert(title: "We couldn't import that budget", offersRetry: true)
		case .saving:
			ErrorAlert(title: "We couldn't save the budget", offersRetry: true)
		case .export:
			ErrorAlert(title: "We couldn't export this budget", offersRetry: true)
		case .maintaining:
			ErrorAlert(
				title: "We couldn't add auto-posted transactions or interest",
				message: "Your balances may be missing some of them. We'll try again every few minutes while this budget is open, and add them as soon as we can."
			)
		}
	}

	private static func bug(details: String, during operation: Operation, saved: Bool?) -> ErrorAlert {
		let (title, message) = switch (operation, saved) {
		case (.open, _): (storage(during: operation).title, "A bug stopped us partway, and nothing in the budget changed.")
		case (.importing, _), (.importingYnab, _): (storage(during: operation).title, "A bug stopped us partway, so there's no new budget.")
		case (.creating, _), (.saving, _): (storage(during: operation).title, "A bug stopped us partway, so no budget was made.")
		case (.export, _): (storage(during: operation).title, "A bug stopped us before any file was saved.")
		case (_, true?): ("We couldn't show these figures", "A bug stopped us while we were reading them. Every change you made before it is saved.")
		case (_, false?): ("We couldn't make that change", "A bug stopped it before it was saved, so nothing in the budget changed.")
		case (_, nil): ("We ran into a bug", "We can't tell whether your last change was saved, so check it before you carry on.")
		}
		return ErrorAlert(title: title, message: "\(message) You can report the bug from Help › Report a Problem… and paste in the details. Reports there are public, and the details can include names or amounts from your budget.", details: details)
	}
}
