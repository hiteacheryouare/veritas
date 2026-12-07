import Foundation
import Observation
import VeritasCore

/// Where copied text goes. The app's is the system pasteboard.
@MainActor
public protocol TextPasteboard {
	func copy(_ text: String)
}

/// Share with an AI (D87 decision 1): the redaction choices, a preview and
/// three ways out. The core writes both texts from one snapshot; this model
/// only passes the choices in and hands the text on.
@MainActor
@Observable
public final class ShareWithAIModel: Identifiable {
	public enum Format: Hashable, Sendable {
		case markdown, json

		public var fileExtension: String {
			switch self {
			case .markdown: "md"
			case .json: "json"
			}
		}
	}

	/// How much of the Markdown the preview shows.
	public static let previewLines = 120

	public let id = UUID()
	public var hidePayees: Bool
	public var hideNotes: Bool
	public var amounts: AiSnapshotAmounts
	public var includesTransactions: Bool
	public var transactionMonths: UInt32
	public private(set) var export: AiSnapshotExport?
	public private(set) var isReading = false
	public private(set) var problem: String?
	public private(set) var copied: Format?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let pasteboard: any TextPasteboard
	@ObservationIgnored private var generation = 0
	@ObservationIgnored private var exportOptions: AiSnapshotOptions?

	public init(workspace: WorkspaceModel, pasteboard: any TextPasteboard, defaults: AiSnapshotOptions = aiSnapshotDefaults()) {
		self.workspace = workspace
		self.pasteboard = pasteboard
		hidePayees = defaults.hidePayees
		hideNotes = defaults.hideNotes
		amounts = defaults.amounts
		includesTransactions = defaults.transactionMonths != nil
		transactionMonths = defaults.transactionMonths ?? 3
	}

	public var options: AiSnapshotOptions {
		AiSnapshotOptions(
			hidePayees: hidePayees,
			hideNotes: hideNotes,
			amounts: amounts,
			transactionMonths: includesTransactions ? transactionMonths : nil
		)
	}

	/// The export, only while it was built with the choices on screen. Text from any other choices is never handed out.
	public var current: AiSnapshotExport? {
		exportOptions == options ? export : nil
	}

	/// Reads the snapshot for the current choices. A newer call wins over an older one still running.
	public func refresh() async {
		generation += 1
		let mine = generation
		let options = options
		isReading = true
		problem = nil
		let today = WorkspaceModel.today()
		let asOf = Self.asOf(AppClock.shared.now)
		do {
			let read = try await workspace.quietly { try await $0.aiSnapshot(options, today: today, asOf: asOf) }
			guard mine == generation else { return }
			export = read
			exportOptions = read == nil ? nil : options
			problem = nil
			copied = nil
			isReading = false
		} catch {
			guard mine == generation else { return }
			export = nil
			exportOptions = nil
			problem = ErrorPresentation.coreMessage(error)
			isReading = false
		}
	}

	public func fail(_ error: any Error) {
		problem = ErrorPresentation.coreMessage(error)
	}

	public func text(_ format: Format) -> String? {
		switch format {
		case .markdown: current?.markdown
		case .json: current?.json
		}
	}

	public func copy(_ format: Format) {
		guard let text = text(format) else { return }
		pasteboard.copy(text)
		copied = format
	}

	public func fileName(_ format: Format) -> String {
		let name = workspace.overview?.name ?? "Budget"
		return "\(name) snapshot \(WorkspaceModel.today()).\(format.fileExtension)"
	}

	/// The first lines of the Markdown, and whether more follow.
	public var preview: (text: String, isCut: Bool)? {
		guard let markdown = current?.markdown else { return nil }
		let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
		guard lines.count > Self.previewLines else { return (markdown, false) }
		return (lines.prefix(Self.previewLines).joined(separator: "\n"), true)
	}

	public var transactionsAreCut: Bool {
		guard let export = current else { return false }
		return export.transactionsListed < export.transactionsInRange
	}

	/// `2026-12-05T14:02:11Z`, the form the core reads.
	nonisolated static func asOf(_ date: Date) -> String {
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withInternetDateTime]
		return formatter.string(from: date)
	}
}
