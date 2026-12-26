import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// Ryan saw the search field flicker each time he picked a group in Settings:
/// the click gave focus to the card, and the card handed it back a moment later,
/// so the field's caret and ring went out and came back.
/// CI runs this in its own process: another suite's window that opens on a text
/// field takes the text editor SwiftUI shares between windows.
@MainActor
@Suite(.serialized)
struct SettingsSearchFocusTests {
	@Test func pickingAGroupLeavesTheSearchFieldAlone() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.isSettingsShown = true
		let window = TakeoverWindow { PresentedOnce(size: .large) { SettingsPopup(model: workspace) } }
		defer { window.close() }
		try await window.waitForTextFocus()
		await window.settle(0.5)
		let editor = try #require(window.window.firstResponder)
		let field = searchFieldPixels(in: window)
		#expect(!field.isEmpty)
		var moves: [String] = []
		let watching = window.window.observe(\.firstResponder, options: [.old, .new]) { _, change in
			MainActor.assumeIsolated {
				moves.append("\(change.oldValue.map { String(describing: $0) } ?? "nil") to \(change.newValue.map { String(describing: $0) } ?? "nil")")
			}
		}
		defer { watching.invalidate() }

		for row in [1, 3, 2] {
			let page = contentPixels(in: window)
			click(CGPoint(x: 220, y: 150 + CGFloat(row) * 34), in: window)
			var redrawn = 0
			let end = ContinuousClock.now + .milliseconds(700)
			while ContinuousClock.now < end {
				window.host.layoutSubtreeIfNeeded()
				if changes(searchFieldPixels(in: window), field) > Self.caret { redrawn += 1 }
				try await Task.sleep(for: .milliseconds(8))
			}
			#expect(contentPixels(in: window) != page, "row \(row) opened its group")
			#expect(moves.isEmpty, "row \(row): the field kept its focus")
			#expect(window.window.firstResponder === editor)
			#expect(redrawn == 0, "row \(row): the field drew the same on every frame, its blinking caret aside")
		}
		window.window.makeFirstResponder(nil)
		#expect(!moves.isEmpty, "a lost focus is recorded")
	}

	/// More bytes than a caret changes as it blinks. The flicker changed over 5,000.
	private static let caret = 1_000

	private func changes(_ a: Data, _ b: Data) -> Int {
		zip(a, b).count { abs(Int($0) - Int($1)) > 8 }
	}

	private func click(_ point: CGPoint, in window: TakeoverWindow) {
		for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
			let event = NSEvent.mouseEvent(
				with: type, location: CGPoint(x: point.x, y: window.host.bounds.height - point.y), modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.window.windowNumber,
				context: nil, eventNumber: 0, clickCount: 1, pressure: 1
			)!
			window.window.sendEvent(event)
		}
	}

	/// The card is 800 by 540 in the middle of a 1000 by 700 window; its search field is at the top left.
	private func searchFieldPixels(in window: TakeoverWindow) -> Data { pixels(CGRect(x: 100, y: 80, width: 252, height: 48), in: window) }

	private func contentPixels(in window: TakeoverWindow) -> Data { pixels(CGRect(x: 360, y: 80, width: 500, height: 540), in: window) }

	private func pixels(_ rect: CGRect, in window: TakeoverWindow) -> Data {
		let host = window.host
		let area = host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
		guard let bitmap = host.bitmapImageRepForCachingDisplay(in: area) else { return Data() }
		host.cacheDisplay(in: area, to: bitmap)
		return bitmap.bitmapData.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.pixelsHigh) } ?? Data()
	}
}
