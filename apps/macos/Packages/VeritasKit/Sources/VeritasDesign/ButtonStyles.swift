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

/// Veritas's buttons (design/components.md). Every kind reads the accent, so
/// the accent setting recolors all of them, and every kind springs down a
/// little on press unless Reduce Motion is on.
public struct VeritasButtonStyle: ButtonStyle {
	public enum Kind: Sendable {
		/// The one action a screen or sheet is for: solid accent with a soft inner highlight.
		case primary
		/// Everything else that is a real button: the accent at 12%, no border.
		case secondary
		/// A text-only action that sits among content, with a tint on hover.
		case ghost
		/// Deletes or discards: the danger color at 12%, with danger ink.
		case destructive
		/// A square symbol button for rows and headers.
		case icon
	}

	public let kind: Kind

	public init(_ kind: Kind) {
		self.kind = kind
	}

	public func makeBody(configuration: Configuration) -> some View {
		VeritasButton(kind: kind, configuration: configuration)
	}

	static let pressedScale: CGFloat = 0.97
	/// The tinted kinds never go past this, so their ink keeps 4.5:1: hover and
	/// press show as an edge in the ink instead of a deeper fill.
	static let tint = 0.12
}

public extension ButtonStyle where Self == VeritasButtonStyle {
	static var primary: VeritasButtonStyle { VeritasButtonStyle(.primary) }
	static var secondary: VeritasButtonStyle { VeritasButtonStyle(.secondary) }
	static var ghost: VeritasButtonStyle { VeritasButtonStyle(.ghost) }
	static var destructive: VeritasButtonStyle { VeritasButtonStyle(.destructive) }
	static var icon: VeritasButtonStyle { VeritasButtonStyle(.icon) }
}

private struct VeritasButton: View {
	let kind: VeritasButtonStyle.Kind
	let configuration: ButtonStyleConfiguration
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.controlSize) private var controlSize
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@State private var isHovering = false

	private var isPressed: Bool { configuration.isPressed }
	private var increasedContrast: Bool { contrast == .increased }

	private var height: CGFloat {
		switch controlSize {
		case .mini: 20
		case .small: Size.controlSmall - 4
		case .large, .extraLarge: Size.control + 4
		default: Size.controlSmall + 2
		}
	}

	private var horizontalPadding: CGFloat {
		switch kind {
		case .icon: 0
		case .ghost: Spacing.s2
		default: controlSize == .large || controlSize == .extraLarge ? Spacing.s5 : controlSize == .small || controlSize == .mini ? Spacing.s2 + 2 : Spacing.s3 + 2
		}
	}

	private var font: Font {
		let size: TextSize = controlSize == .large || controlSize == .extraLarge ? .heading : .body
		return .text(size, weight: kind == .primary ? .semibold : .medium)
	}

	private var ink: Color {
		switch kind {
		case .primary: .textOnAccent
		case .secondary, .ghost: .accent
		case .destructive: .danger
		case .icon: isHovering || isPressed ? .textPrimary : .textSecondary
		}
	}

	private var shape: RoundedRectangle {
		RoundedRectangle(cornerRadius: kind == .icon ? Radius.field : Radius.control, style: .continuous)
	}

	var body: some View {
		configuration.label
			.font(font)
			.lineLimit(1)
			.foregroundStyle(ink)
			.padding(.horizontal, horizontalPadding)
			.frame(minWidth: kind == .icon ? height : nil, minHeight: height)
			.background { background }
			.overlay { border }
			.contentShape(shape)
			.scaleEffect(isPressed && !reduceMotion && kind != .ghost ? VeritasButtonStyle.pressedScale : 1)
			.opacity(isEnabled ? 1 : 0.45)
			.motion(.press, value: isPressed)
			.motion(.instant, value: isHovering)
			.onHover { isHovering = isEnabled && $0 }
	}

	@ViewBuilder private var background: some View {
		switch kind {
		case .primary:
			shape.fill(Color.accentFill)
				.overlay {
					if !reduceTransparency && !increasedContrast {
						shape.fill(LinearGradient(colors: [Color.textOnAccent.opacity(0.22), Color.textOnAccent.opacity(0)], startPoint: .top, endPoint: .center))
							.padding(1)
					}
				}
				.overlay { if isPressed { shape.fill(Color.surfaceScrim.opacity(0.35)) } else if isHovering { shape.fill(Color.textOnAccent.opacity(0.08)) } }
				.shadow(color: reduceTransparency ? .clear : Color.shadowSoft, radius: 2, y: 1)
		case .secondary:
			shape.fill(Color.accent.opacity(VeritasButtonStyle.tint))
				.overlay { shape.strokeBorder(Color.accent.opacity(isPressed ? 0.6 : isHovering ? 0.3 : 0)) }
		case .destructive:
			shape.fill(Color.danger.opacity(VeritasButtonStyle.tint))
				.overlay { shape.strokeBorder(Color.danger.opacity(isPressed ? 0.6 : isHovering ? 0.3 : 0)) }
		case .ghost:
			shape.fill(Color.accent.opacity(isPressed ? VeritasButtonStyle.tint : isHovering ? 0.08 : 0))
		case .icon:
			shape.fill(isPressed ? Color.surfaceSelected : isHovering ? Color.surfaceHover : .clear)
		}
	}

	@ViewBuilder private var border: some View {
		if increasedContrast {
			switch kind {
			case .primary: shape.strokeBorder(Color.textPrimary.opacity(0.6))
			case .secondary, .ghost: shape.strokeBorder(Color.accent)
			case .destructive: shape.strokeBorder(Color.danger)
			case .icon: shape.strokeBorder(Color.edgeControl)
			}
		}
	}
}
