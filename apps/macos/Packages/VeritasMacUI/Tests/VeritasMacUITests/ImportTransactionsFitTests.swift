import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A bank file's review, on the real core: a QIF whose memorized transactions
/// are left out says so under the rows. The review hugs its content up to the
/// window (design/system.md, medium takeover), so those lines sit above the
/// footer and the body scrolls only when the window can't hold it all.
@MainActor
@Suite(.serialized)
struct ImportTransactionsFitTests {
	typealias Real = TakeoverRealFitTests

	static func checkingQIF(filePath: String = #filePath) throws -> Data {
		try Data(contentsOf: URL(filePath: filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/qif/checking.qif")
			.standardizedFileURL)
	}

	static func scrollViews(in view: NSView) -> [NSScrollView] {
		(view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
	}

	@Test(arguments: Real.sizes)
	func theLeftOutLineSitsAboveTheFooter(window: CGSize) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = ImportTransactionsModel(workspace: workspace, file: try Self.checkingQIF(), fileName: "january.qif", accountID: TakeoverJourneyTests.checking, accountName: "Checking", today: "2026-12-01")
			let frame = Real.Frame()
			let host = TakeoverWindow(size: window) { Real.Presented(frame: frame, size: ImportTransactionsSheet.size) { ImportTransactionsSheet(model: model) } }
			defer { host.close() }
			try #require(await host.until(60) { model.preview != nil && frame.rect.height > 0 }, "\(String(describing: model.problem))")
			try #require(model.preview?.losses.contains { $0.contains("memorized") } == true, "\(model.preview?.losses ?? [])")
			await host.settle(0.6)
			let size = ImportTransactionsSheet.size
			#expect(Real.misfit("bank file review", frame, size, in: window) == nil, "\(Real.misfit("bank file review", frame, size, in: window) ?? "")")
			let body = try #require(Self.scrollViews(in: host.host).first, "the body scrolls when it must")
			let hidden = (body.documentView?.frame.height ?? 0) - body.contentView.bounds.height
			let roomLeft = window.height - 2 * Spacing.s5 - frame.rect.height
			#expect(hidden <= 1 || roomLeft <= 1, "\(Int(hidden)) pt of the review sits under the footer while the window has \(Int(roomLeft)) pt to spare")
		}
	}
}
