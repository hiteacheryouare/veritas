import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Renders the sidebar header with each seasonal layer, moving and under
/// Reduce Motion, light and dark, into target/screenshots/seasonal.
@MainActor
struct SeasonalScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/seasonal")
		.standardizedFileURL

	@Test(arguments: SeasonalLayer.allCases)
	func header(layer: SeasonalLayer) throws {
		let state = SeasonalState(layers: [layer], budgetAge: layer == .budgetBirthday ? 1 : nil)
		for reduceMotion in [false, true] {
			let header = VStack(alignment: .leading, spacing: Spacing.s2) {
				SidebarLockup(seasonal: state, isStill: reduceMotion)
				Text("Household").font(.text(.body, weight: .semibold))
				if let age = state.budgetAge {
					Text(SeasonalWords.birthday(age)).font(.text(.caption)).foregroundStyle(.textSecondary)
				}
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s2)
			.frame(width: Size.sidebar, height: 96, alignment: .topLeading)
			.background {
				SeasonalHeaderLayer(state: state, lockupCenter: CGPoint(x: Spacing.s4 + VeritasLockup.width(capHeight: SidebarLockup.capHeight) / 2, y: Spacing.s2 + SidebarLockup.capHeight), isStill: reduceMotion)
			}
			.background(Color.surfaceSidebar)
			try render(header, named: "\(layer.rawValue)\(reduceMotion ? "-still" : "")")
		}
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view)
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: Date().addingTimeInterval(0.3))
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
