import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A real library whose next YNAB preview is read by the real core and then held until released,
/// so an older preview can come back after the user has already made a newer change.
private final class HoldingLibrary: BudgetLibrary, @unchecked Sendable {
	private let real: CoreBudgetLibrary
	private let lock = NSLock()
	private var holdNext = false
	private var held: CheckedContinuation<Void, Never>?
	private var handedBack = 0

	init(real: CoreBudgetLibrary) { self.real = real }

	func holdNextPreview() { lock.withLock { holdNext = true } }
	var isHolding: Bool { lock.withLock { held != nil } }
	var previewsHandedBack: Int { lock.withLock { handedBack } }
	func release() {
		let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
			defer { held = nil }
			return held
		}
		waiting?.resume()
	}

	func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview {
		let shown = try await real.ynabPreview(request)
		let holding = lock.withLock { () -> Bool in
			defer { holdNext = false }
			return holdNext
		}
		if holding {
			await withCheckedContinuation { waiting in lock.withLock { held = waiting } }
		}
		lock.withLock { handedBack += 1 }
		return shown
	}

	func newBudgetDirectory() -> URL { real.newBudgetDirectory() }
	func listBudgets() async throws -> [BudgetListingItem] { try await real.listBudgets() }
	func open(directory: URL) async throws -> any BudgetSession { try await real.open(directory: directory) }
	func importActualZip(_ zip: URL, into directory: URL) async throws -> any BudgetSession { try await real.importActualZip(zip, into: directory) }
	func createBudget(_ budget: NewBudget, into directory: URL) async throws -> any BudgetSession { try await real.createBudget(budget, into: directory) }
	func currencies() async throws -> [CurrencyOption] { try await real.currencies() }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try await real.evaluateAmount(text, style: style) }
	func trashBudget(at folder: URL) async throws { try await real.trashBudget(at: folder) }
	func createYnabBudget(name: String, request: YnabRequest, into directory: URL) async throws -> any BudgetSession {
		try await real.createYnabBudget(name: name, request: request, into: directory)
	}
}

/// The sheet never treats an older preview as the answer to a newer change.
@MainActor
struct YnabStalePreviewTests {
	@Test(.timeLimit(.minutes(1))) func aPreviewThatReturnsAfterANewerChangeDoesNotMakeTheSheetFresh() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let library = HoldingLibrary(real: CoreBudgetLibrary(budgetsDirectory: budgets))
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		let url = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/ynab/checking-Register.csv")
			.standardizedFileURL
		let model = YnabImportModel(
			workspace: workspace,
			library: library,
			files: [YnabFile(name: "checking-Register.csv", bytes: try Data(contentsOf: url))],
			today: "2026-12-01",
			debounce: .seconds(1)
		)
		await model.load()
		model.choose(currency: "USD")
		await model.settle()
		model.next()

		library.holdNextPreview()
		model.setKind(.checking, for: "Checking")
		while !library.isHolding { try await Task.sleep(for: .milliseconds(10)) }
		model.setKind(.savings, for: "Savings")
		library.holdNextPreview()
		let handedBack = library.previewsHandedBack
		library.release()
		while library.previewsHandedBack == handedBack { try await Task.sleep(for: .milliseconds(5)) }
		while !library.isHolding { try await Task.sleep(for: .milliseconds(10)) }
		#expect(model.isStale, "the preview that came back knows nothing of the second change")
		#expect(!model.canContinue)
		#expect(model.preview?.accounts.first { $0.name == "Savings" }?.chosen == nil)

		library.release()
		await model.settle()
		#expect(!model.isStale)
		#expect(model.preview?.accounts.first { $0.name == "Savings" }?.chosen == .savings)
		#expect(model.canContinue)
	}

	@Test func aBlockedPreviewKeepsTheAccountTypesTheUserChose() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let library = CoreBudgetLibrary(budgetsDirectory: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		let url = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/ynab/checking-Register.csv")
			.standardizedFileURL
		let model = YnabImportModel(
			workspace: workspace,
			library: library,
			files: [YnabFile(name: "checking-Register.csv", bytes: try Data(contentsOf: url))],
			today: "2026-12-01"
		)
		await model.load()
		model.choose(currency: "USD")
		await model.settle()
		model.next()
		model.setKind(.checking, for: "Checking")
		model.setKind(.savings, for: "Savings")
		await model.settle()
		model.back()
		model.choose(numberStyle: .dotComma)
		await model.settle()
		#expect(model.blockers.contains { if case .decimalMark = $0 { true } else { false } }, "\(model.blockers)")
		#expect(model.preview?.accounts.isEmpty == true)
		model.choose(numberStyle: .commaDot)
		await model.settle()
		#expect(model.accountKinds == ["Checking": .checking, "Savings": .savings])
		#expect(model.canContinue)
	}
}
