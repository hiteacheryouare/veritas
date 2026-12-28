import SwiftUI

/// A drop shadow from design/tokens.css (`shadow-card`, `shadow-card-raised`, `shadow-dialog`).
/// Reduce Transparency drops it and leaves the hairline.
public struct Shadow: Sendable {
	public let color: ColorToken
	public let radius: CGFloat
	public let y: CGFloat

	public static let card = Shadow(color: .shadowSoft, radius: 6, y: 2)
	/// A card that has risen under the pointer.
	public static let raisedCard = Shadow(color: .shadowSoft, radius: 12, y: 5)
	public static let dialog = Shadow(color: .shadow, radius: 32, y: 12)
}

public extension View {
	func shadow(_ shadow: Shadow) -> some View {
		modifier(ShadowModifier(shadow: shadow))
	}
}

private struct ShadowModifier: ViewModifier {
	let shadow: Shadow
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	func body(content: Content) -> some View {
		content.shadow(color: reduceTransparency ? .clear : Color(shadow.color), radius: shadow.radius, y: shadow.y)
	}
}
