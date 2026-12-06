import SwiftUI

/// A text button in the accent's text color. The system's `.link` style uses
/// the tint, and the tint is the accent's fill, which is too dark to read as
/// text on a dark window.
public struct AccentLinkButtonStyle: ButtonStyle {
	public init() {}

	public func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.foregroundStyle(.accent)
			.opacity(configuration.isPressed ? 0.7 : 1)
			.contentShape(.rect)
	}
}

public extension ButtonStyle where Self == AccentLinkButtonStyle {
	static var accentLink: AccentLinkButtonStyle { AccentLinkButtonStyle() }
}
