import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Settings, the Integrity report and Open budget, light and dark, into
/// target/screenshots/shell for review.
@MainActor
@Suite(.processGlobals)
struct ShellScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/shell")
		.standardizedFileURL

	@Test func backups() async throws {
		let model = await openStub()
		let settings = try #require(model.settings)
		await settings.chooseBackupFolder(StubLaunch.backupFolder)
		await settings.backUpNow()
		await settings.load()
		try render(BackupSettingsView(settings: settings) { StorageSettingsView(model: model) }.settingsPage().frame(width: 900, height: 820), named: "settings-backups")
	}

	@Test func watchingTheBudgetsFolder() async throws {
		let library = StubLibrary(readOnly: nil, importError: nil, folders: StubFolders())
		let model = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: ScratchPanels())
		await model.reopen(document: StubLaunch.budgetDocument)
		try render(StorageSettingsView(model: model).settingsPage().frame(width: 900, height: 620), named: "settings-watch-folder")
		await model.chooseFolderToWatch()
		#expect(model.watchedFolderName == "Budgets")
		try render(StorageSettingsView(model: model).settingsPage().frame(width: 900, height: 620), named: "settings-watch-folder-watching")
	}

	@Test func failedBackup() async throws {
		let library = StubLibrary(readOnly: nil, importError: nil, hasFindings: false, backupFails: true)
		let model = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await model.reopen(document: StubLaunch.budgetDocument)
		let settings = try #require(model.settings)
		await settings.chooseBackupFolder(StubLaunch.backupFolder)
		await settings.backUpNow()
		await settings.load()
		try render(BackupSettingsView(settings: settings) { StorageSettingsView(model: model) }.settingsPage().frame(width: 900, height: 820), named: "settings-backup-failed")
	}

	@Test func integrityReport() throws {
		let findings = [
			AuditFinding(check: .unpairedTransfer, detail: nil, table: "transactions", id: "t1", related: nil),
			AuditFinding(check: .splitSumMismatch, detail: "The parts add up to 40.00 of 45.00.", table: "transactions", id: "s1", related: nil)
		]
		try render(IntegrityReportSheet(report: .budget(findings: findings)), named: "integrity-report")
		try render(IntegrityReportSheet(report: .budget(findings: [])), named: "integrity-report-clean")
		try render(IntegrityReportSheet(report: .refusedImport(problems: 2)), named: "integrity-report-refused-import")
	}

	@Test func sidebarWithTheBudgetSwitcher() async throws {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "Side business", document: URL(filePath: "/budgets/Side business.veritas"))
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), recents: recents, format: MoneyFormat())
		await model.reopen(document: StubLaunch.budgetDocument)
		#expect(recents.entries(besides: model.overview?.document).map(\.name) == ["Side business"])
		try render(SidebarView(model: model).frame(width: 252, height: 640), named: "sidebar-budget-switcher")
	}

	@Test func openBudget() async throws {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "Side business", document: URL(filePath: "/budgets/Side business.veritas"))
		recents.opened(name: "Household", document: URL(filePath: "/budgets/Household.veritas"))
		try render(OpenBudgetSheet(recents: recents, open: { _ in }, openOther: {}, delete: { _ in }), named: "open-budget")
	}

	@Test func noticeOfEachTone() throws {
		let stack = VStack(spacing: 0) {
			Notice(.error, "We couldn't back up Household.", action: .init("Show Settings") {}, dismiss: {})
			Notice(.warning, "This budget is open in another window, so it's read-only here.", dismiss: {})
			Notice(.action, "3 suggestions are waiting for you.", action: .init("Review") {}, dismiss: {})
			Notice(.info, "Car loan was due Nov 12, and 2 other bills are due by Nov 18.", action: .init("Show Bills") {}, dismiss: {})
			Notice(.success, "Household is backed up.", dismiss: {})
		}
		try render(stack.frame(width: 760).environment(\.rendersOffscreen, true), named: "notice-tones")
	}

	private func openStub() async -> WorkspaceModel {
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await model.reopen(document: StubLaunch.budgetDocument)
		return model
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceRaised))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}

struct SettingsSectionTests {
	@Test func onlyTheGroupsThatWorkAreShown() {
		// D69: Tags comes back when it works. Magic Money shows when the app provides its setting.
		#expect(SettingsGroup.allCases.map(\.title) == ["Appearance", "Sidebar", "Budget screen", "Dates & numbers", "Celebrations & nudges", "Backups", "Import & export", "Magic Money"])
	}
}

/// The Budget screen and its actions, light and dark, into target/screenshots/budget.
@MainActor
@Suite(.processGlobals)
struct BudgetScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/budget")
		.standardizedFileURL

	@Test func budget() async throws {
		let (workspace, screen) = await openBudget()
		await screen.load()
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1000, height: 900), named: "budget")
	}

	@Test func editing() async throws {
		let (workspace, screen) = await openBudget()
		await screen.load()
		screen.beginEditing("groceries")
		screen.editing?.type("+")
		screen.editing?.type("412.00+40")
		var turns = 0
		while screen.editing?.preview == nil, turns < 100 {
			try await Task.sleep(for: .milliseconds(10))
			turns += 1
		}
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1000, height: 420), named: "budget-editing")
	}

	@Test func dense() async throws {
		let (workspace, screen) = await openBudget()
		await screen.load()
		workspace.setDense(true)
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1000, height: 640), named: "budget-dense")
	}

	/// design/layouts.md, multi-month budget: a 1280 window's page, two months
	/// at the narrowest that fits them, an edit in another month, and Dense.
	@Test(arguments: [(1028.0, "budget-months"), (772.0, "budget-months-narrow")])
	func months(width: Double, name: String) async throws {
		let (workspace, screen) = await openBudget(months: nil)
		await screen.fit(MonthsLayout.fitting(pageWidth: width))
		await screen.open()
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: width, height: 760), named: name)
	}

	@Test func monthsEditingAndDense() async throws {
		let (workspace, screen) = await openBudget(months: nil)
		await screen.fit(MonthsLayout.fitting(pageWidth: 1028))
		await screen.open()
		screen.beginEditing("gas", in: Month(year: 2026, month: 12))
		screen.editing?.type("150")
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1028, height: 520), named: "budget-months-editing")
		screen.cancelEditing()
		workspace.setDense(true)
		try render(BudgetScreen(workspace: workspace, screen: screen).frame(width: 1028, height: 640), named: "budget-months-dense")
	}

	@Test func moveBudget() async throws {
		let (workspace, screen) = await openBudget()
		await screen.load()
		try render(MoveBudgetSheet(screen: screen, from: "groceries"), named: "move-budget")
	}

	@Test func cover() async throws {
		let (_, screen) = await openBudget()
		await screen.load()
		let dining = try #require(screen.envelope("dining"))
		try render(CoverPopover(screen: screen, envelope: dining, split: { _ in }, close: {}), named: "cover-overspending")
	}

	@Test func goals() async throws {
		let (workspace, goals) = await openGoals()
		try render(GoalsScreen(workspace: workspace, goals: goals).frame(width: 1100, height: 640), named: "goals")
	}

	@Test func newGoal() async throws {
		let (_, goals) = await openGoals()
		try render(NewGoalSheet(goals: goals), named: "new-goal")
	}

	@Test func closeGoal() async throws {
		let (_, goals) = await openGoals()
		let japan = try #require(goals.open.first { $0.id == "japan" })
		let closer = goals.closer(for: japan)
		await closer.open()
		try render(BudgetSplit(closer), named: "close-goal")
	}

	@Test func deleteMovingHistory() async throws {
		let (_, screen) = await openBudget()
		await screen.load()
		let dining = try #require(screen.envelope("dining"))
		try render(DeleteMovingHistorySheet(model: DeleteMovingModel(screen: screen, envelope: dining, taxBucket: nil), transactions: 14, budgetedMonths: 6), named: "delete-moving-history")
	}

	private func openGoals() async -> (WorkspaceModel, GoalsScreenModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		return (workspace, goals)
	}

	/// One month unless a test asks for more, `nil` for Auto.
	private func openBudget(months: Int? = 1) async -> (WorkspaceModel, BudgetScreenModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(months)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		return (workspace, screen)
	}

	private func render(_ view: some View, named name: String, settle: TimeInterval = 0.4) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceRaised))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			// The screen loads its month in a task; let it land before drawing.
			RunLoop.main.run(until: .now.addingTimeInterval(settle))
			host.frame.size = host.fittingSize
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
