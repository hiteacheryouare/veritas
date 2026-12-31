import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// A report that can't load still says so, and offers its way out, to VoiceOver as well as on screen.
@MainActor
@Suite(.serialized, .processGlobals)
struct ReportFailureReachTests {
	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	/// The window as an assistive app reads it: each element's identifier and label.
	private func reachable(_ view: some View, size: CGSize = CGSize(width: 1000, height: 820), until id: String) async -> [(id: String, label: String)] {
		let window = TakeoverWindow(size: size) { view }
		defer { window.close() }
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		var found: [(id: String, label: String)] = []
		_ = await window.until(10) {
			_ = window.window.accessibilityHitTest(window.window.convertPoint(toScreen: CGPoint(x: window.host.bounds.midX, y: window.host.bounds.midY)))
			found = Self.elements(in: window.host)
			return found.contains { $0.id == id }
		}
		return found
	}

	private static func elements(in root: Any) -> [(id: String, label: String)] {
		func text(_ name: String) -> String { ConfirmButtonPressTests.attribute(name, of: root) as? String ?? "" }
		let children = ConfirmButtonPressTests.attribute("AXChildren", of: root) as? [Any] ?? []
		return [(text("AXIdentifier"), text("AXTitle"))] + children.flatMap { elements(in: $0) }
	}

	@Test func aStatementThatFailsKeepsTheWayToTheOthers() async throws {
		let workspace = await workspace()
		let model = StatementsModel(workspace: workspace, today: "2026-11-09")
		await model.show(.incomeStatement)
		workspace.sampleReadFailure = .Storage(message: "disk I/O error")
		await model.show(.balanceSheet)
		#expect(model.failure != nil)
		let found = await reachable(StatementsScreen(workspace: workspace, model: model), until: "loadFailure.retry").map(\.id)
		#expect(found.contains("loadFailure.retry"), "\(found)")
		#expect(found.contains("statements.kind") && found.contains("statements.period"), "\(found)")
		try ReportFailureReachTests.capture(StatementsScreen(workspace: workspace, model: model), named: "statement-failed")
		workspace.sampleReadFailure = nil
		await model.show(.cashFlow)
		#expect(model.failure == nil && model.document?.kind == .cashFlow)
	}

	@Test func theCardEditorsErrorAndItsTryAgainCanBeReached() async throws {
		let workspace = await workspace()
		let dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		let card = try #require(dashboard.sheet?.cards.first { $0.kind == .moneyWent })
		let editor = CardEditorModel(workspace: workspace, card: card, kind: .moneyWent)
		await editor.load()
		let size = CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight)
		let drawn = await reachable(CardEditor(model: editor, reports: []) { _ in true }, size: size, until: "cardEditor.preview")
		#expect(drawn.contains { $0.id == "cardEditor.preview" && $0.label == card.spoken(format: editor.format) })
		workspace.sampleReadFailure = .Storage(message: "disk I/O error")
		await editor.refresh()
		let failed = await reachable(CardEditor(model: editor, reports: []) { _ in true }, size: size, until: "cardEditor.failure.retry").map(\.id)
		#expect(failed.contains("cardEditor.failure.retry") && !failed.contains("cardEditor.preview"), "\(failed)")
	}

	@Test func aGalleryTileThatFailsSaysSo() async throws {
		let workspace = await workspace()
		let gallery = CardGalleryModel(workspace: workspace, sheet: DashboardSheet(id: "p", name: "", cards: []), reports: [])
		let choice = try #require(gallery.choices.first)
		workspace.sampleReadFailure = .Storage(message: "disk I/O error")
		await gallery.draw(choice)
		guard case .failed(let failure) = gallery.previews[choice.id] else { Issue.record("no failure"); return }
		let id = "cardGallery.card.\(choice.id)"
		let found = await reachable(CardGallery(model: gallery, add: { _ in }, customize: { _ in }), until: id)
		let tile = try #require(found.first { $0.id == id })
		#expect(tile.label.hasSuffix(failure.title), "\(tile.label)")
	}

	static func capture(_ view: some View, named name: String) throws {
		let (host, window) = ReportLayoutTests.host(view, size: CGSize(width: 1000, height: 820)) { _ in true }
		defer { window.close() }
		RunLoop.main.run(until: .now.addingTimeInterval(0.4))
		try ReportLayoutTests.capture(host, named: name)
	}
}
