import SwiftUI

/// Previous and next arrows with the current view between them: ‹ November 2026 ›.
/// The middle is a plain label unless the caller passes a control to show there.
public struct ArrowStepper<Middle: View>: View {
	public enum Size {
		case toolbar
		case large
	}

	let previousTitle: String
	let nextTitle: String
	let previousID: String
	let nextID: String
	let canGoBack: Bool
	let canGoForward: Bool
	let size: Size
	let previous: () -> Void
	let next: () -> Void
	let middle: Middle

	public init(
		previousTitle: String,
		nextTitle: String,
		previousID: String,
		nextID: String,
		canGoBack: Bool = true,
		canGoForward: Bool,
		size: Size = .toolbar,
		previous: @escaping () -> Void,
		next: @escaping () -> Void,
		@ViewBuilder middle: () -> Middle
	) {
		self.previousTitle = previousTitle
		self.nextTitle = nextTitle
		self.previousID = previousID
		self.nextID = nextID
		self.canGoBack = canGoBack
		self.canGoForward = canGoForward
		self.size = size
		self.previous = previous
		self.next = next
		self.middle = middle()
	}

	public var body: some View {
		HStack(spacing: Spacing.s2) {
			arrow("chevron.left", title: previousTitle, id: previousID, enabled: canGoBack, action: previous)
			middle
				.font(.text(.body, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.lineLimit(1)
				.monospacedDigit()
			arrow("chevron.right", title: nextTitle, id: nextID, enabled: canGoForward, action: next)
		}
		.fixedSize()
	}

	private func arrow(_ symbol: String, title: String, id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: size == .large ? 15 : 12, weight: .semibold))
				.frame(width: size == .large ? 40 : 24, height: size == .large ? 40 : 24)
				.background(.surfaceControl, in: .circle)
				.overlay { Circle().strokeBorder(Color.edgeControl) }
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.disabled(!enabled)
		.opacity(enabled ? 1 : 0.4)
		.help(title)
		.accessibilityLabel(title)
		.accessibilityIdentifier(id)
	}
}

public struct StepperLabel: View {
	let text: String
	let id: String

	public init(text: String, id: String) {
		self.text = text
		self.id = id
	}

	public var body: some View {
		Text(text).accessibilityIdentifier(id)
	}
}

extension ArrowStepper where Middle == StepperLabel {
	public init(
		_ label: String,
		previousTitle: String,
		nextTitle: String,
		previousID: String,
		nextID: String,
		canGoBack: Bool = true,
		canGoForward: Bool,
		size: Size = .toolbar,
		labelID: String,
		previous: @escaping () -> Void,
		next: @escaping () -> Void
	) {
		self.init(
			previousTitle: previousTitle, nextTitle: nextTitle, previousID: previousID, nextID: nextID,
			canGoBack: canGoBack, canGoForward: canGoForward, size: size, previous: previous, next: next
		) { StepperLabel(text: label, id: labelID) }
	}
}
