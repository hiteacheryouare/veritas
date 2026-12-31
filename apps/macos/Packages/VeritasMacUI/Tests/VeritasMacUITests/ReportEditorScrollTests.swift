import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The report editor's options reach Add Filter with the wheel over them, at the size the dialog opens.
@MainActor
@Suite(.serialized, .processGlobals)
struct ReportEditorScrollTests {
	@Test func theWheelOverTheOptionsReachesAddFilter() async throws {
		let workspace = try await InterestScreens.workspace(.plain), reports = CustomReportsModel(workspace: workspace)
		await reports.startNew()
		let window = TakeoverWindow(size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight)) { ReportEditor(model: reports) }
		defer { window.close() }
		let more = try await ConfirmButtonPressTests.find("customReport.more", in: window)
		_ = more.perform(NSSelectorFromString("accessibilityPerformPress"))
		_ = try await window.middle(of: "filters.add")
		await window.settle(0.5)

		let over = CGPoint(x: EditorShell<EmptyView, EmptyView>.controlsWidth / 2, y: window.host.bounds.midY)
		let hit = try #require(window.host.hitTest(window.host.convert(CGPoint(x: over.x, y: window.host.bounds.height - over.y), from: nil)))
		let options = try #require(hit as? NSScrollView ?? hit.enclosingScrollView, "the wheel lands on \(hit)")
		let visible = { options.convert(options.contentView.frame, to: nil) }
		let add = { let point = try await window.middle(of: "filters.add"); return CGPoint(x: point.x, y: window.host.bounds.height - point.y) }
		let before = try await add()
		#expect(!visible().contains(before), "Add Filter starts below the fold, at \(before) of \(visible())")
		for _ in 0..<16 {
			let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -100, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
			options.scrollWheel(with: wheel)
			await window.settle(0.05)
		}
		await window.settle(0.5)
		let after = try await add()
		#expect(visible().contains(after), "Add Filter is at \(after) of \(visible())")
	}

	/// The row a press adds is below the fold, so the form goes to it.
	@Test func addFilterBringsTheNewRowIntoView() async throws {
		let workspace = try await InterestScreens.workspace(.plain), reports = CustomReportsModel(workspace: workspace)
		await reports.startNew()
		let window = TakeoverWindow(size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight)) { ReportEditor(model: reports) }
		defer { window.close() }
		try await ConfirmButtonPressTests.press("customReport.more", in: window)
		_ = try await window.middle(of: "filters.add")
		await window.settle(0.5)
		let point = CGPoint(x: EditorShell<EmptyView, EmptyView>.controlsWidth / 2, y: window.host.bounds.midY)
		let options = try #require(TakeoverWindow.views(in: window.host, of: NSScrollView.self).first { $0.convert($0.bounds, to: nil).contains(point) })

		try await ConfirmButtonPressTests.press("filters.add", in: window)
		let value = try #require(try await ConfirmButtonPressTests.find("filters.value", in: window) as? any NSAccessibilityElementProtocol)
		let visible = options.convert(options.contentView.frame, to: nil)
		let row = { window.window.convertFromScreen(value.accessibilityFrame()) }
		#expect(await window.until(5) { visible.contains(row()) }, "the new filter is at \(row()) of \(visible)")
	}
}
