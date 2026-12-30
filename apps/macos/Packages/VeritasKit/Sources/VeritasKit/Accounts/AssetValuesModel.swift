import Foundation
import Observation
import VeritasCore

public extension ValueCadence {
	static let choices: [ValueCadence] = [.off, .monthly, .quarterly, .yearly]

	var title: String {
		switch self {
		case .off: "Off"
		case .monthly: "Monthly"
		case .quarterly: "Quarterly"
		case .yearly: "Yearly"
		}
	}
}

public extension ValueSource {
	var title: String {
		switch self {
		case .manual: "Entered"
		case .statement: "Statement"
		case .import: "From the file"
		}
	}
}

public extension MoneyFormat {
	/// VAL-12.4: "+$300.00" and "-$100.00". Zero has no sign.
	func signedCurrency(_ minorUnits: Int64) -> String {
		minorUnits > 0 ? "+" + currency(minorUnits) : currency(minorUnits)
	}
}

/// A valued account's stated values, its cadence and its badge (VAL-6, VAL-12).
@MainActor
@Observable
public final class AssetValuesModel {
	public let accountID: String
	public private(set) var status: AssetValueStatus?
	public private(set) var values: [AssetValue] = []
	public private(set) var problem: String?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: () -> String

	public init(workspace: WorkspaceModel, accountID: String, today: @escaping () -> String = { WorkspaceModel.today() }) {
		self.workspace = workspace
		self.accountID = accountID
		self.today = today
	}

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	/// Update value is offered only where VAL-2.1 allows a value.
	public var canUpdate: Bool { status?.eligible == true && !isReadOnly }
	public var hasValues: Bool { !values.isEmpty }
	/// The stated values' dates, for the balance graph's markers (VAL-6.2).
	public var markedDates: Set<String> { Set(values.map(\.date)) }

	public func load() async {
		let id = accountID
		let today = today()
		guard let found = await workspace.report({ try await $0.assetValueStatus(id, today: today) }) else { return }
		status = found
		values = await workspace.report { try await $0.assetValues(id) } ?? []
	}

	public func editor(_ value: AssetValue? = nil) -> AssetValueEditorModel {
		AssetValueEditorModel(workspace: workspace, accountID: accountID, accountName: status?.accountName ?? "", editing: value, today: today())
	}

	public func setCadence(_ cadence: ValueCadence) async {
		guard status?.cadence != cadence else { return }
		problem = nil
		if await workspace.perform(.setAssetValueCadence(accountId: accountID, cadence: cadence), inline: { problem = $0 }) {
			await load()
		}
	}

	/// VAL-3.4's prompt and VAL-2.7's line, read before Delete is confirmed.
	public func deletion(_ value: AssetValue) async -> AssetValueDelete? {
		let today = today()
		return await workspace.report { try await $0.assetValueDeletePreview(value.id, today: today) }
	}

	@discardableResult
	public func delete(_ value: AssetValue) async -> Bool {
		problem = nil
		let done = await workspace.perform(.deleteAssetValue(valueId: value.id), inline: { problem = $0 })
		if done { await load() }
		return done
	}
}

/// The "Update value: {account}" sheet (VAL-12.4), for a new value or an edit
/// of one. The figures and the effect line come from the core (VAL-8.3, VAL-2.7).
@MainActor
@Observable
public final class AssetValueEditorModel: Identifiable {
	public let id = UUID()
	public let accountID: String
	public let accountName: String
	public let editing: AssetValue?
	public var date: Date {
		didSet { schedulePreview() }
	}
	public let amount: AmountFieldModel
	public var note: String
	public private(set) var preview: AssetValuePreview?
	public private(set) var problem: String?
	/// Set once a statement filled the fields: saving records source `statement` (VAL-10).
	public private(set) var statement: AssetStatementValue?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String
	@ObservationIgnored private var previewTask: Task<Void, Never>?

	public init(workspace: WorkspaceModel, accountID: String, accountName: String, editing: AssetValue?, today: String, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		self.accountID = accountID
		self.accountName = accountName
		self.editing = editing
		self.today = today
		date = editing.flatMap { CivilDate.date($0.date) } ?? CivilDate.date(today) ?? AppClock.shared.now
		amount = AmountFieldModel(amount: editing?.value ?? 0, style: workspace.numberStyle, reader: reader)
		if editing == nil { amount.type("") }
		note = editing?.note ?? ""
	}

	public var title: String { "Update value: \(accountName)" }
	public var format: MoneyFormat { workspace.format }
	public var dateText: String { CivilDate.text(date) }
	public var latestDate: Date { CivilDate.date(today) ?? AppClock.shared.now }

	/// Called as the amount is typed, so the lines follow the field.
	public func amountChanged() { schedulePreview() }

	private func schedulePreview() {
		previewTask?.cancel()
		previewTask = Task { [weak self] in
			try? await Task.sleep(for: .milliseconds(150))
			guard !Task.isCancelled else { return }
			await self?.refreshPreview()
		}
	}

	public func refreshPreview() async {
		guard let value = await amount.peek() else {
			preview = nil
			return
		}
		let request = (accountID, dateText, value, editing?.id, today)
		do {
			preview = try await workspace.quietly {
				try await $0.assetValuePreview(request.0, date: request.1, value: request.2, editing: request.3, today: request.4)
			}
			problem = nil
		} catch {
			preview = nil
			if case .inline(let message) = ErrorPresentation(error) { problem = message }
		}
	}

	/// VAL-10.1: the statement's value and date fill the fields, which stay
	/// editable. Nothing is saved until Save.
	public func useStatement(_ file: Data) async {
		let request = (accountID, file, today)
		do {
			guard let found = try await workspace.quietly({ try await $0.assetStatementValue(request.0, file: request.1, today: request.2) }) else { return }
			statement = found
			if let day = found.date.flatMap({ CivilDate.date($0) }) { date = day }
			amount.type(found.value.map { CoreAmountReader().editText($0, style: workspace.numberStyle) } ?? "")
			problem = found.date == nil ? "The statement doesn't give a date for its value, so choose one." : nil
			await refreshPreview()
		} catch {
			if case .inline(let message) = ErrorPresentation(error) {
				problem = message
			} else {
				problem = "We couldn't read a value from that file. Choose the OFX or QFX statement your brokerage gave you for this account."
			}
		}
	}

	/// VAL-10.3's line, or that the account already has this value.
	public var statementLine: String? {
		guard let statement else { return nil }
		if let line = statement.belowZeroLine { return line }
		if statement.unchanged { return "The account already has this statement's value." }
		return statement.replacesLine
	}

	@discardableResult
	public func save() async -> Bool {
		guard let value = await amount.commit() else {
			problem = amount.problem
			return false
		}
		problem = nil
		let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
		let note = trimmed.isEmpty ? nil : trimmed
		if statement != nil, editing == nil {
			return await workspace.perform(.setStatementValue(accountId: accountID, date: dateText, value: value, today: today), inline: { problem = $0 })
		}
		let command: Command = if let editing {
			.editAssetValue(valueId: editing.id, date: dateText, value: value, note: note, today: today)
		} else {
			.setAssetValue(accountId: accountID, date: dateText, value: value, note: note, today: today)
		}
		return await workspace.perform(command, inline: { problem = $0 })
	}
}

/// "Update values": one row per account past its update date (VAL-12.4), then one per loan
/// rate to check (INT-2.4). A row left alone saves nothing and stays due; the rest are one undo step.
@MainActor
@Observable
public final class UpdateAllValuesModel: Identifiable {
	@MainActor
	@Observable
	public final class Row: Identifiable {
		public let status: AssetValueStatus
		public let field: AmountFieldModel

		init(status: AssetValueStatus, style: NumberStyle, reader: any AmountReader) {
			self.status = status
			field = AmountFieldModel(amount: 0, style: style, reader: reader)
			field.type("")
		}

		public nonisolated var id: String { status.accountId }
		public var isBlank: Bool { field.text.trimmingCharacters(in: .whitespaces).isEmpty }
	}

	@MainActor
	@Observable
	public final class RateRow: Identifiable {
		public nonisolated let id: String
		public let name: String
		public let check: LoanRateCheck
		public var isSame = false
		public var stopsAsking = false
		public var text = "" {
			didSet {
				guard text != oldValue else { return }
				question.typedAnother()
				if !isBlank { isSame = false }
			}
		}
		fileprivate var question: LoanRateQuestion

		init(id: String, name: String, check: LoanRateCheck) {
			self.id = id
			self.name = name
			self.check = check
			question = LoanRateQuestion(known: check.rateE8)
		}

		/// A new rate above 100%, once they have tried to save it.
		public func rateWarning(_ words: InterestWords) -> String? { isSame || stopsAsking ? nil : question.asked.map(words.aboveAHundred) }

		var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
	}

	public let id = UUID()
	public private(set) var rows: [Row] = []
	public private(set) var rates: [RateRow] = []
	public private(set) var hasLoaded = false
	public private(set) var isSaving = false
	public private(set) var problem: String?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String
	@ObservationIgnored private let reader: any AmountReader

	public init(workspace: WorkspaceModel, today: String = WorkspaceModel.today(), reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		self.today = today
		self.reader = reader
	}

	public var format: MoneyFormat { workspace.format }
	public var words: InterestWords { InterestWords(workspace) }

	public func load() async {
		let today = today
		let found = await workspace.report { try await $0.overdueAssetValues(today: today) } ?? []
		let style = workspace.numberStyle
		rows = found.map { Row(status: $0, style: style, reader: reader) }
		rates = workspace.ratesToCheck.map { due in
			RateRow(id: due.accountID, name: due.name, check: due.check)
		}
		hasLoaded = true
	}

	/// Each loan's warning with its name, for VoiceOver.
	public var rateWarnings: [String] { rates.compactMap(namedWarning) }

	private func namedWarning(_ row: RateRow) -> String? { row.rateWarning(words).map { "\(row.name): \($0)" } }

	/// "{value} on {date}", the row's last stated value.
	public func lastLine(_ row: Row) -> String? {
		guard let value = row.status.latestValue, let date = row.status.latestDate else { return nil }
		return "\(format.currency(value)) on \(RegisterDates.full(date))"
	}

	public var linesToRead: LinesToRead { LinesToRead(warnings: Dictionary(uniqueKeysWithValues: rates.map { ($0.id, namedWarning($0)) })) }

	@discardableResult
	public func save(having read: LinesToRead) async -> Bool {
		guard !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		var values: [AccountValue] = []
		for row in rows where !row.isBlank {
			guard let value = await row.field.commit() else {
				problem = "\(row.status.accountName): \(row.field.problem ?? "We can't read this value. Enter it again.")"
				return false
			}
			values.append(AccountValue(accountId: row.status.accountId, value: value))
		}
		var answers: [AccountRateAnswer] = []
		for row in rates {
			if row.stopsAsking {
				answers.append(AccountRateAnswer(accountId: row.id, answer: .neverAsk))
			} else if row.isSame {
				answers.append(AccountRateAnswer(accountId: row.id, answer: .still))
			} else if !row.isBlank {
				let typed = readLoanRate(text: row.text)
				guard case .rate(let rateE8) = typed else {
					problem = InterestWords.problem(typed, typed: row.text, isLoan: true).map { "\(row.name): \($0)" }
					return false
				}
				row.question.ask(about: rateE8)
				answers.append(AccountRateAnswer(accountId: row.id, answer: .new(rateE8: rateE8)))
			}
		}
		problem = nil
		guard !linesToRead.hasNew(since: read) else { return false }
		guard !values.isEmpty || !answers.isEmpty else { return true }
		return await workspace.perform(.updateAssetValues(values: values, today: today, rates: answers), inline: { problem = $0 })
	}
}

extension WorkspaceModel {
	/// Loans whose rate it's time to check, in the sidebar's order.
	public var ratesToCheck: [(accountID: String, name: String, check: LoanRateCheck)] {
		guard let waiting = interest?.accounts else { return [] }
		return (overview?.accounts ?? []).compactMap { account in
			waiting.first { $0.accountId == account.id }?.rateCheck.map { (account.id, account.name, $0) }
		}
	}
}

/// Which off-budget accounts take a value and which are past their update
/// date, for the Accounts screen's badges, menus and "Update all values…".
@MainActor
@Observable
public final class ValuedAccountsModel {
	public private(set) var statuses: [String: AssetValueStatus] = [:]
	public private(set) var overdue: [AssetValueStatus] = []

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: () -> String

	public init(workspace: WorkspaceModel, today: @escaping () -> String = { WorkspaceModel.today() }) {
		self.workspace = workspace
		self.today = today
	}

	public func load(_ accountIDs: [String]) async {
		let today = today()
		let loaded = await workspace.report { session in
			var found: [String: AssetValueStatus] = [:]
			for id in accountIDs {
				found[id] = try await session.assetValueStatus(id, today: today)
			}
			return (found, try await session.overdueAssetValues(today: today))
		}
		guard let loaded else { return }
		(statuses, overdue) = loaded
	}

	public func canUpdate(_ accountID: String) -> Bool {
		statuses[accountID]?.eligible == true && workspace.readOnly == nil
	}

	public func badge(_ accountID: String) -> String? { statuses[accountID]?.badge }
}

/// The register's date words, shared by Kit models that write a date into a line.
public enum RegisterDates {
	public static func full(_ date: String) -> String {
		CivilDate.date(date) == nil ? date : DatePreferences.text(civil: date)
	}
}
