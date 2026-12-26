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
		var gap: CGRect?
		let host = NSHostingView(rootView: RegisterTable(model: model, open: { _ in }, delete: { _ in }) { gap = $0 }.frame(width: 1000, height: 600))
		host.frame.size = CGSize(width: 1000, height: 600)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		let table = try #require(Self.table(in: host))
		let scroll = try #require(table.enclosingScrollView)
		#expect(gap == nil)

		workspace.sampleReadFailure = .Storage(message: "disk I/O error")
		let first = RegisterModel.pageSize
		table.scrollRowToVisible(first + 3)
		await settle(host) { gap != nil }
		#expect(model.failure == nil && model.row(at: first - 1) != nil, "the rows before it stay")
		let row = scroll.contentView.convert(table.rect(ofRow: first), to: scroll)
		#expect(abs(try #require(gap).minY - row.minY) < 1, "it starts where the first missing row would be")

		table.scrollRowToVisible(0)
		await settle(host) { gap == nil }
		#expect(gap == nil, "it scrolls away with its rows")

		table.scrollRowToVisible(first + 3)
		await settle(host) { gap != nil }
		workspace.sampleReadFailure = nil
		await model.retryPages()
		await settle(host) { gap == nil }
		#expect(gap == nil && model.loadedRow(at: first) != nil)
	}

	@Test func theMessageAndTryAgainFitTheTwoRowsTheyStandIn() {
		let failure = LoadFailure(FfiError.Storage(message: "disk I/O error"), loading: .combinedRegister)
		let host = NSHostingView(rootView: LoadFailureView(failure: failure, place: .card) {}.frame(width: 640).fixedSize(horizontal: false, vertical: true))
		#expect(host.fittingSize.height <= 64)
	}
}
