import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// What a waiting row draws, read back from its picture. VoiceOver has words of its own.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestDrawnTextTests {
	@Test(.enabled("Vision reads text on this machine") { await WrappedWallPictureTests.visionReadsTheWall() })
	func onlyAnEstimateIsDrawnWithAbout() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.unpaidWaiting), "carloan")
			let window = TakeoverWindow { AccountNeedsYou(model: model, open: { _ in }).padding().background(.surfaceWindow) }
			defer { window.close() }
			await window.settle(0.6)
			let bitmap = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
			window.host.cacheDisplay(in: window.host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			let drawn = try WrappedWallPictureTests.lines(in: png).joined(separator: " ")
			#expect(drawn.contains("43.27") && drawn.contains("90.00"), "\(drawn)")
			#expect(drawn.ranges(of: "about").count == 1, "October's row has it and the typed entry's doesn't: \(drawn)")
		}
	}
}
