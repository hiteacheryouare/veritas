import CoreGraphics
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// December's snow behind a Wrapped figure has to show on every card's
/// surface: the indigo and deep cards take the bright snow, and the mint card,
/// where white snow barely differs from the paper, rings each flake with a
/// darker edge.
struct WrappedSnowTests {
	private static func srgb(_ color: Color) throws -> RGBA {
		let resolved = color.resolve(in: EnvironmentValues())
		let converted = try #require(resolved.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil))
		let parts = try #require(converted.components)
		let hex = parts.prefix(3).map { UInt32((min(max($0, 0), 1) * 255).rounded()) }.reduce(0) { $0 << 8 | $1 }
		return RGBA(hex, alpha: parts[3])
	}

	@Test(arguments: WrappedMoment.Kind.allCases)
	func snowShowsOnEveryWrappedCard(kind: WrappedMoment.Kind) throws {
		let theme = WrappedTheme.of(kind)
		let surface = WrappedTheme.tokens(kind).background.light
		let flake = try Self.srgb(theme.snow)
		let edge = try Self.srgb(theme.snowEdge)
		let readsAlone = Contrast.ratio(flake, surface) >= 3
		let ringed = edge.alpha > 0 && Contrast.ratio(Contrast.over(edge, surface), flake) > Contrast.ratio(surface, flake)
		#expect(readsAlone || ringed, "\(kind)'s snow, \(flake.hexString) on \(surface.hexString), neither stands out nor has an edge that sets it apart")
	}
}
