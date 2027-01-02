import SwiftUI

/// Previous and next arrows with the current view between them: ‹ November 2026 ›.
/// The middle is a plain label unless the caller passes a control to show there.
public struct ArrowStepper<Middle: View>: View {
	public enum Scale {
		case toolbar
		case large
	}

	let previousTitle: String
	let nextTitle: String
	let previousID: String
	let nextID: String
	let canGoBack: Bool
	let canGoForward: Bool
	let keys: (previous: String, next: String)
	let scale: Scale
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
		scale: Scale = .toolbar,
		keys: (previous: String, next: String) = ("⌘←", "⌘→"),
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
		self.scale = scale
		self.keys = keys
		self.previous = previous
		self.next = next
		self.middle = middle()
	}

	public var body: some View {
		HStack(spacing: Spacing.s2) {
			arrow("chevron.left", title: previousTitle, key: keys.previous, id: previousID, enabled: canGoBack, action: previous)
			middle
				.font(.text(.body, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.lineLimit(1)
				.monospacedDigit()
			arrow("chevron.right", title: nextTitle, key: keys.next, id: nextID, enabled: canGoForward, action: next)
		}
		.fixedSize()
	}

	private func arrow(_ symbol: String, title: String, key: String, id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: scale == .large ? 15 : 12, weight: .semibold))
				.frame(width: scale == .large ? 40 : 24, height: scale == .large ? 40 : 24)
				.background(.surfaceControl, in: .circle)
				.overlay { Circle().strokeBorder(Color.edgeControl) }
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.disabled(!enabled)
		.opacity(enabled ? 1 : 0.4)
		.help("\(title) (\(key))")
		.accessibilityLabel(title)
		.accessibilityIdentifier(id)
	}
}

public struct StepperLabel: View {
	let text: String
	let id: String
	let widest: String?
	let marker: String?
	let roll: (year: Int, start: Date?)?
	let turnsCorner: Bool

	/// With `marker`, a dot sits under the text and VoiceOver reads the marker's text instead.
	/// `roll` rolls the year up from the one before, and `turnsCorner` puts the text on a page with its corner up.
	public init(text: String, id: String, widest: String? = nil, marker: String? = nil, roll: (year: Int, start: Date?)? = nil, turnsCorner: Bool = false) {
		self.text = text
		self.id = id
		self.widest = widest
		self.marker = marker
		self.roll = roll
		self.turnsCorner = turnsCorner
	}

	/// With `widest`, the label takes that text's width, so the arrows stay put as it changes.
	public var body: some View {
		ZStack {
			if let widest {
				Text(widest).hidden().accessibilityHidden(true)
			}
			title
				.background {
					if turnsCorner {
						TurnedPage().padding(.horizontal, -Spacing.s2).padding(.vertical, -Spacing.s1)
					}
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(marker ?? text)
				.accessibilityAddTraits(.isStaticText)
				.accessibilityIdentifier(id)
		}
		.overlay(alignment: .bottom) {
			Circle()
				.fill(Color.accent)
				.frame(width: 5, height: 5)
				.offset(y: 9)
				.opacity(marker == nil ? 0 : 1)
				.accessibilityHidden(true)
		}
	}

	@ViewBuilder private var title: some View {
		if let roll {
			PlayedOnce(from: roll.start, length: YearRoll.length) { YearRoll(text, year: roll.year, time: $0) }
		} else {
			Text(text)
		}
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
		scale: Scale = .toolbar,
		keys: (previous: String, next: String) = ("⌘←", "⌘→"),
		labelID: String,
		widest: String? = nil,
		marker: String? = nil,
		previous: @escaping () -> Void,
		next: @escaping () -> Void
	) {
		self.init(
			previousTitle: previousTitle, nextTitle: nextTitle, previousID: previousID, nextID: nextID,
			canGoBack: canGoBack, canGoForward: canGoForward, scale: scale, keys: keys, previous: previous, next: next
		) { StepperLabel(text: label, id: labelID, widest: widest, marker: marker) }
	}
}
