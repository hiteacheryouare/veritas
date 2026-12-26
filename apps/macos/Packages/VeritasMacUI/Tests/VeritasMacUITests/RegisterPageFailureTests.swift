import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// A later page of a register that can't be read is said where its rows would be.
@MainActor
struct RegisterPageFailureTests {
	private static func table(in view: NSView) -> NSTableView? {
		(view as? NSTableView) ?? view.subviews.lazy.compactMap(table).first
	}

	private func settle(_ host: NSView, until done: () -> Bool) async {
		for _ in 0..<300 where !done() {
			host.layoutSubtreeIfNeeded()
			try? await Task.sleep(for: .milliseconds(10))
		}
	}

	@Test func theGapIsPlacedOverTheRowsThatFailedAndGoesOnceTheyLoad() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = RegisterModel(workspace: workspace, scope: .account(accountId: "checking"))
		await model.load()
		try #require(model.total > RegisterModel.pageSize + 4)
		let host = NSHostingView(rootView: RegisterTable(model: model, open: { _ in }, delete: { _ in }).frame(width: 1000, height: 600))
		host.frame.size = CGSize(width: 1000, height: 600)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		let table = try #require(Self.table(in: host))
		let scroll = try #require(table.enclosingScrollView)
		var strip: PageFailureStrip? { scroll.subviews.lazy.compactMap { $0 as? PageFailureStrip }.first }
		#expect(strip == nil)

		workspace.sampleReadFailure = .Storage(message: "disk I/O error")
		let first = RegisterModel.pageSize
		table.scrollRowToVisible(first + 3)
		await settle(host) { strip != nil }
		#expect(model.failure == nil && model.row(at: first - 1) != nil, "the rows before it stay")
		let row = scroll.contentView.convert(table.rect(ofRow: first), to: scroll)
		let shown = try #require(strip)
		#expect(abs(shown.frame.minY - row.minY) < 1, "it starts where the first missing row would be")
		#expect(shown.frame.height == PageFailureStrip.height)

		let middle = NSPoint(x: shown.frame.midX, y: shown.frame.midY)
		let hit = try #require(scroll.superview.flatMap { scroll.hitTest(scroll.convert(middle, to: $0)) })
		#expect(hit.isDescendant(of: shown))
		// Sending a real wheel event stops the test process's run loop, which ends the run early.
		#expect(sequence(first: hit as NSResponder, next: \.nextResponder).contains { $0 === scroll }, "a scroll that starts on it reaches the rows")
		let children = scroll.accessibilityChildren() ?? []
		#expect(children.contains { ($0 as? NSView)?.isDescendant(of: shown) == true || (($0 as? NSAccessibilityElementProtocol)?.accessibilityIdentifier?() ?? "").hasPrefix("register.pageFailure") }, "VoiceOver reaches it: \(children)")

		table.scrollRowToVisible(model.total - 1)
		await settle(host) { strip != nil }
		let header = try #require(table.headerView)
		#expect(abs(try #require(strip).frame.minY - header.convert(header.bounds, to: scroll).maxY) < 1, "it stops under the header")

		table.scrollRowToVisible(0)
		await settle(host) { strip == nil }
		#expect(strip == nil, "it scrolls away with its rows")

		table.scrollRowToVisible(first + 3)
		await settle(host) { strip != nil }
		workspace.sampleReadFailure = nil
		await model.retryPages()
		await settle(host) { strip == nil }
		#expect(strip == nil && model.loadedRow(at: first) != nil)
	}

	@Test func theMessageAndTryAgainFitTheTwoRowsTheyStandIn() {
		let failure = LoadFailure(FfiError.Storage(message: "disk I/O error"), loading: .combinedRegister)
		let host = NSHostingView(rootView: LoadFailureView(failure: failure, place: .card) {}.frame(width: 640).fixedSize(horizontal: false, vertical: true))
		#expect(host.fittingSize.height <= PageFailureStrip.height)
	}
}
