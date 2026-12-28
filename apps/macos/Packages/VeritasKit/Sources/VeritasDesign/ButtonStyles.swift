import SwiftUI

/// A text button in the accent's ink, for a link inside a sentence.
public struct AccentLinkButtonStyle: ButtonStyle {
	@Environment(\.isEnabled) private var isEnabled

	public init() {}

	public func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.foregroundStyle(.accent)
			.opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
			.contentShape(.rect)
	}
}

public extension ButtonStyle where Self == AccentLinkButtonStyle {
	static var accentLink: AccentLinkButtonStyle { AccentLinkButtonStyle() }
}

/// Veritas's buttons (design/components.md). The kinds with a background are
/// the system's Liquid Glass, so they keep its shape, press response and
/// accessibility fallbacks; the kinds that sit among content are drawn here.
/// Every kind reads the accent, so the accent setting recolors all of them.
public struct VeritasButtonStyle: PrimitiveButtonStyle {
	public enum Kind: Sendable {
		/// The one action a view or dialog is for: prominent glass in the accent's fill.
		case primary
		/// Every other button with a background: clear glass.
		case secondary
		/// An action among content (the design system's `plain` kind): accent ink, a soft tint on hover.
		case ghost
		/// Delete or Discard that opens a confirm: clear glass with a red label.
		case destructive
		/// Only the confirming button of a danger confirm: prominent glass in red.
		case destructiveProminent
		/// A symbol-only button in content.
		case icon
	}

	public let kind: Kind

	public init(_ kind: Kind) {
		self.kind = kind
	}

	public func makeBody(configuration: Configuration) -> some View {
		KindButton(kind: kind, configuration: configuration)
	}

	static let pressedScale: CGFloat = 0.97

	/// The tint a prominent kind gives its glass: the fill darkened for the glass's lift
	/// (design/tokens.md, "Fill under glass"). The flat fill reads too light under it.
	static func glassTint(_ kind: Kind, accent: AccentPalette) -> ColorToken? {
		switch kind {
		case .primary: accent.glassFill
		case .destructiveProminent: .dangerGlassFill
		default: nil
		}
	}
}

public extension EnvironmentValues {
	/// True where a view is drawn off screen with `ImageRenderer`, which draws nothing
	/// at all once glass is in the tree and leaves scroll views blank. Glass kinds then
	/// draw a flat stand-in and dialog bodies lay out without scrolling.
	@Entry var rendersOffscreen = false
}

private struct KindButton: View {
	let kind: VeritasButtonStyle.Kind
	let configuration: PrimitiveButtonStyleConfiguration
	@Environment(\.rendersOffscreen) private var rendersOffscreen
	@Environment(\.appearsActive) private var appearsActive
	@Environment(\.isEnabled) private var isEnabled

	private var isProminent: Bool { kind == .primary || kind == .destructiveProminent }

	var body: some View {
		if rendersOffscreen, kind != .ghost, kind != .icon, !isProminent || isEnabled {
			Button(configuration)
				.buttonStyle(FlatStandIn(kind: kind))
				.opacity(isEnabled ? 1 : 0.45)
		} else if isProminent, !appearsActive || !isEnabled {
			Button(configuration)
				.buttonStyle(InactiveProminent(kind: kind))
		} else {
			glass
		}
	}

	@ViewBuilder private var glass: some View {
		switch kind {
		case .primary:
			Button(configuration)
				.buttonStyle(.glassProminent)
				.tint(VeritasButtonStyle.glassTint(kind, accent: AccentSelection.shared.palette).map(Color.init))
				.foregroundStyle(.textOnAccent)
				.fontWeight(.semibold)
		case .destructiveProminent:
			Button(configuration)
				.buttonStyle(.glassProminent)
				.tint(VeritasButtonStyle.glassTint(kind, accent: AccentSelection.shared.palette).map(Color.init))
				.foregroundStyle(Color.tone(.danger, .onFill))
				.fontWeight(.semibold)
		case .secondary:
			Button(configuration)
				.buttonStyle(.glass)
				.tint(nil)
				.foregroundStyle(.textPrimary)
				.fontWeight(.medium)
		case .destructive:
			Button(configuration)
				.buttonStyle(.glass)
				.tint(nil)
				.foregroundStyle(.danger)
				.fontWeight(.medium)
		case .ghost, .icon:
			Button(configuration)
				.buttonStyle(ContentButtonStyle(kind: kind))
		}
	}
}

private struct FlatStandIn: ButtonStyle {
	let kind: VeritasButtonStyle.Kind

	func makeBody(configuration: Configuration) -> some View {
		let (fill, label): (Color, Color) = switch kind {
		case .primary: (.accentFill, .textOnAccent)
		case .destructiveProminent: (.tone(.danger, .fill), .tone(.danger, .onFill))
		case .destructive: (.surfaceControl, .danger)
		default: (.surfaceControl, .textPrimary)
		}
		configuration.label
			.foregroundStyle(label)
			.padding(.horizontal, Spacing.s3)
			.frame(minHeight: Size.control)
			.background(fill, in: .capsule)
			.overlay { if kind == .secondary || kind == .destructive { Capsule().strokeBorder(Color.edgeControl) } }
	}
}

/// An inactive window, or a disabled button, drains the prominent glass and leaves its
/// label on near-white, so the prominent kinds draw solid there and stay visible. Sized
/// to the glass button it stands in for, so nothing moves when the window changes focus.
struct InactiveProminent: ButtonStyle {
	let kind: VeritasButtonStyle.Kind
	@Environment(\.controlSize) private var controlSize
	@Environment(\.isEnabled) private var isEnabled

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.fontWeight(.semibold)
			.foregroundStyle(kind == .destructiveProminent ? Color.danger : .textPrimary)
			.padding(.horizontal, glass.padding)
			.frame(minHeight: glass.height)
			.background(Color.surfaceSelected, in: .capsule)
			.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
	}

	private var glass: (height: CGFloat, padding: CGFloat) { Self.metrics(controlSize) }

	/// The system glass button's height and side padding at each control size, measured
	/// on macOS 27 (ButtonGlassTests checks them against the real button).
	static func metrics(_ size: ControlSize) -> (height: CGFloat, padding: CGFloat) {
		switch size {
		case .mini, .small: (20, 10)
		case .large: (28, 14)
		case .extraLarge: (36, 18)
		default: (24, 12)
		}
	}
}

public extension PrimitiveButtonStyle where Self == VeritasButtonStyle {
	static var primary: VeritasButtonStyle { VeritasButtonStyle(.primary) }
	static var secondary: VeritasButtonStyle { VeritasButtonStyle(.secondary) }
	static var ghost: VeritasButtonStyle { VeritasButtonStyle(.ghost) }
	static var destructive: VeritasButtonStyle { VeritasButtonStyle(.destructive) }
	static var destructiveProminent: VeritasButtonStyle { VeritasButtonStyle(.destructiveProminent) }
	static var icon: VeritasButtonStyle { VeritasButtonStyle(.icon) }
}

/// A figure that opens something. `.plain` fades a disabled label, and a figure in a
/// read-only budget is still there to be read.
public struct FigureButtonStyle: ButtonStyle {
	public init() {}

	public func makeBody(configuration: Configuration) -> some View {
		configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
	}
}

public extension ButtonStyle where Self == FigureButtonStyle {
	static var figure: FigureButtonStyle { FigureButtonStyle() }
}

/// The kinds that sit among content and never take glass: `.ghost` and `.icon`.
private struct ContentButtonStyle: ButtonStyle {
	let kind: VeritasButtonStyle.Kind

	func makeBody(configuration: Configuration) -> some View {
		ContentButton(kind: kind, configuration: configuration)
	}
}

private struct ContentButton: View {
	let kind: VeritasButtonStyle.Kind
	let configuration: ButtonStyleConfiguration
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.controlSize) private var controlSize
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isHovering = false

	private var isPressed: Bool { configuration.isPressed }

	private var height: CGFloat {
		switch controlSize {
		case .mini, .small: Size.controlSmall
		case .large: Size.controlLarge
		case .extraLarge: Size.controlXL
		default: Size.control
		}
	}

	private var shape: RoundedRectangle {
		RoundedRectangle(cornerRadius: kind == .icon ? Radius.field : Radius.control, style: .continuous)
	}

	private var ink: Color {
		if kind == .icon {
			return isHovering || isPressed ? .textPrimary : .textSecondary
		}
		return .accent
	}

	private var fill: Color {
		if kind == .icon {
			return isPressed ? .surfaceSelected : isHovering ? .surfaceHover : .clear
		}
		return isPressed ? .tone(.accent, .washStrong) : isHovering ? .accentSoft : .clear
	}

	var body: some View {
		configuration.label
			.font(.text(controlSize == .large || controlSize == .extraLarge ? .heading : .body, weight: .medium))
			.lineLimit(1)
			.foregroundStyle(ink)
			.padding(.horizontal, kind == .icon ? 0 : Spacing.s2)
			.frame(minWidth: kind == .icon ? height : nil, minHeight: height)
			.background(fill, in: shape)
			.overlay {
				if contrast == .increased {
					shape.strokeBorder(kind == .icon ? Color.textTertiary : Color.accent)
				}
			}
			.contentShape(shape)
			.scaleEffect(isPressed && !reduceMotion ? VeritasButtonStyle.pressedScale : 1)
			.opacity(isEnabled ? 1 : 0.45)
			.motion(.press, value: isPressed)
			.motion(.instant, value: isHovering)
			.onHover { isHovering = isEnabled && $0 }
	}
}

public extension View {
	/// Switches and checkboxes put a white knob or check on the tint, so they take the accent's fill
	/// locally; the root tint is the ink. A toggle that sets its own `.toggleStyle` needs this after it.
	func veritasToggle() -> some View {
		tint(Color.accentFill)
	}

	/// A window's root: the accent's ink as the tint, and every toggle under it on the accent's fill.
	func veritasRootTint() -> some View {
		tint(Color.accent).toggleStyle(VeritasToggleStyle())
	}
}

/// The system toggle for its context, taking the accent's fill, so a checkbox that sets no style
/// of its own still puts its white check on a dark enough box.
public struct VeritasToggleStyle: ToggleStyle {
	public init() {}

	public func makeBody(configuration: Configuration) -> some View {
		Toggle(configuration)
			.tint(Color.accentFill)
	}
}
