import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct ButtonGlassTests {
	@Test func theProminentKindsTintTheirGlassWithTheGlassFillNotTheFlatFill() {
		let marigold = AccentPreset.marigold.palette
		#expect(VeritasButtonStyle.glassTint(.primary, accent: marigold) == marigold.glassFill)
		#expect(VeritasButtonStyle.glassTint(.primary, accent: marigold) != marigold.fill, "dark Marigold's flat fill reads 3.9:1 under the glass")
		#expect(VeritasButtonStyle.glassTint(.destructiveProminent, accent: marigold) == .dangerGlassFill)
		#expect(VeritasButtonStyle.glassTint(.destructiveProminent, accent: marigold) != .tone(.danger, .fill))
		for kind in [VeritasButtonStyle.Kind.secondary, .ghost, .destructive, .icon] {
			#expect(VeritasButtonStyle.glassTint(kind, accent: marigold) == nil, "\(kind) takes no tint")
		}
	}

	@Test(arguments: [ControlSize.small, .regular, .large, .extraLarge])
	func theInactiveCapsuleIsAsTallAsTheGlassButtonItStandsIn(for size: ControlSize) {
		let glass = NSHostingView(rootView: Button("Save") {}.buttonStyle(.glassProminent).controlSize(size)).fittingSize
		#expect(InactiveProminent.metrics(size).height == glass.height, "\(size): the glass button is \(glass.height) tall")
	}

	@Test func aDisabledAccentLinkDimsLikeTheOtherKinds() throws {
		func inkAlpha(disabled: Bool) throws -> CGFloat {
			let renderer = ImageRenderer(content: Button("Today") {}.buttonStyle(.accentLink).disabled(disabled))
			renderer.scale = 2
			let image = try #require(renderer.nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil))
			let bitmap = NSBitmapImageRep(cgImage: image)
			var darkest: CGFloat = 0
			for x in 0..<bitmap.pixelsWide {
				for y in 0..<bitmap.pixelsHigh {
					darkest = max(darkest, bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0)
				}
			}
			return darkest
		}
		let enabled = try inkAlpha(disabled: false)
		let disabled = try inkAlpha(disabled: true)
		#expect(abs(disabled - enabled * 0.45) < 0.05, "enabled ink \(enabled), disabled ink \(disabled)")
	}
}
