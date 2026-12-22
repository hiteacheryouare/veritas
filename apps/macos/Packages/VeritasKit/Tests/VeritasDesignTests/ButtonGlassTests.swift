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
}
