import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// Go › Back with a card opened on Reports shrinks the card back into the
/// grid first, and only the next Back leaves the page. SwiftUI builds no
/// accessibility tree in a test process, so the card's state is read from
/// the Back step it offers and from what the page draws.
@MainActor
@Suite(.serialized, .processGlobals)
struct ReportCardBackTests {
	private func opened() async throws -> (WorkspaceModel, DashboardModel, DashboardCard) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		return (workspace, dashboard, try #require(dashboard.sheet?.cards.first))
	}

	@Test func backShrinksAnOpenedCardBeforeLeavingReports() async throws {
		let (workspace, dashboard, card) = try await opened()
		workspace.go(to: .screen(.bills))
		workspace.go(to: .screen(.reports))
		let screen = DashboardScreen(workspace: workspace, model: dashboard, opening: card.id)
		let (host, window) = Self.host(screen)
		defer { window.close() }
		try await Self.wait { workspace.pageBack != nil }
		try #require(workspace.pageBack != nil, "the opened card offers a step back")
		try await Self.wait { false }
		let cardDrawn = Self.drawing(of: host)

		workspace.goBack()
		try await Self.wait { Self.drawing(of: host) != cardDrawn }
		#expect(Self.drawing(of: host) != cardDrawn, "the card shrank back into the grid")
		#expect(workspace.destination == .screen(.reports))
		#expect(workspace.pageBack == nil)

		workspace.goBack()
		#expect(workspace.destination == .screen(.bills))
	}

	@Test func aCardAPinOpenedLeavesForThePageBefore() async throws {
		let (workspace, dashboard, card) = try await opened()
		workspace.go(to: .screen(.bills))
		workspace.go(to: .report(.card(id: card.id)))
		let screen = DashboardScreen(workspace: workspace, model: dashboard, opening: card.id)
		let (_, window) = Self.host(screen)
		defer { window.close() }
		try await Self.wait { false }
		#expect(workspace.pageBack == nil, "there's no grid under a pinned card to shrink into")
		workspace.goBack()
		#expect(workspace.destination == .screen(.bills))
	}

	/// On screen, so the page's tasks run, but invisible.
	private static func host(_ view: some View) -> (NSView, NSWindow) {
		let host = NSHostingView(rootView: view.background(.surfaceWindow))
		host.frame.size = CGSize(width: 1000, height: 700)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFront(nil)
		return (host, window)
	}

	/// Up to two seconds, with the main actor free for the page's own tasks.
	private static func wait(until ready: () -> Bool) async throws {
		for _ in 0..<100 where !ready() {
			try await Task.sleep(for: .milliseconds(20))
		}
	}

	private static func drawing(of view: NSView) -> Data? {
		guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
		view.cacheDisplay(in: view.bounds, to: bitmap)
		return bitmap.tiffRepresentation
	}
}
