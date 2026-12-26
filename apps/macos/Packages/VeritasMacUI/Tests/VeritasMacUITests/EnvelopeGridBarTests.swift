import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// design/layouts.md: one month draws each envelope's drain bar beside its
/// name. The grid gives the bar its 100 whenever the page shows it, and only a
/// row narrower than the page ever lays out lets it shrink. The bar here is the
/// grid's own slot, laid out and drawn in a window, measured where it lands.
@MainActor
@Suite(.serialized)
struct EnvelopeGridBarTests {
	@MainActor private final class Measured {
		var bar: CGFloat = -1
		var name: CGFloat = -1
	}

	/// The row a page this wide lays out: the page's gutters come off first.
	private static func row(page: CGFloat) -> CGFloat {
		page - 2 * Spacing.s5
	}

	private static func widths(inRow width: CGFloat) async throws -> (bar: CGFloat, name: CGFloat) {
		let measured = Measured()
		let grid = EnvelopeGrid(dense: false) {
			Color.clear
				.overlay(alignment: .leading) { Text("Groceries") }
				.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured.name = $0 }
		} bar: {
			Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured.bar = $0 }
		} budgeted: {
			Text("$400.00")
		} spent: {
			Text("$312.18")
		} available: {
			Text("$87.82")
		}
		.environment(\.showsDrainBar, true)
		.environment(\.showsSpentColumn, true)
		let host = NSHostingView(rootView: grid.frame(width: width))
		host.frame = CGRect(x: 0, y: 0, width: width, height: 60)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.alphaValue = 0
		window.contentView = host
		window.orderFront(nil)
		defer { window.close() }
		for _ in 0..<50 where measured.bar < 0 || measured.name < 0 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(10))
		}
		return (measured.bar, measured.name)
	}

	@Test(arguments: [1200.0, 1280.0, 1680.0])
	func aWindowThatShowsTheBarDrawsItAtItsFullWidth(window: Double) async throws {
		let page = window - Size.sidebar - 1
		let row = Self.row(page: page)
		try #require(row >= EnvelopeLayout.widthWithBar, "a \(Int(window)) window shows the bar")
		#expect(try await Self.widths(inRow: row).bar == 100)
	}

	@Test func theNarrowestRowThatShowsTheBarStillDrawsItAtItsFullWidth() async throws {
		#expect(try await Self.widths(inRow: EnvelopeLayout.widthWithBar).bar == 100)
	}

	@Test func theMinimumWindowHidesTheBarRatherThanSqueezeIt() {
		let page = WorkspaceWindow.minimumSize.width - Size.sidebar - 1
		#expect(Self.row(page: page) < EnvelopeLayout.widthWithBar, "at the minimum the page hides the bar")
	}

	@Test(arguments: [(674.0, false), (749.0, false), (750.0, true), (900.0, true)])
	func theDrainBarRuleReadsThePagesWidth(page: Double, shows: Bool) {
		#expect(EnvelopeLayout.showsBar(pageWidth: page) == shows)
	}

	@Test func aRowTooNarrowForTheBarShrinksItBeforeTheName() async throws {
		let drawn = try await Self.widths(inRow: 620)
		#expect(drawn.bar > 0 && drawn.bar < 100, "the bar gives first: \(drawn.bar)")
		#expect(drawn.name >= EnvelopeLayout.nameMinimum, "the name keeps its minimum: \(drawn.name)")
	}
}
