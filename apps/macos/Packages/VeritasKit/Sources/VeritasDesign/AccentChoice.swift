import Foundation
import Observation
import os

/// The accent colors a person can choose in Settings. Each one is a full set:
/// the ink for text and rings, the fill for buttons and the To Budget card,
/// and the soft tint for selected rows, so no choice can leave a pair unreadable.
public enum AccentChoice: String, CaseIterable, Sendable, Identifiable {
	case indigo
	case cerulean
	case pine
	case graphite

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .indigo: "Indigo"
		case .cerulean: "Cerulean"
		case .pine: "Pine"
		case .graphite: "Graphite"
		}
	}

	/// What `accent` and `focusRing` resolve to.
	public var ink: ColorToken {
		switch self {
		case .indigo: ColorToken(light: RGBA(0x23169c), dark: RGBA(0x98acff))
		case .cerulean: ColorToken(light: RGBA(0x00688b), dark: RGBA(0x59bbe6))
		case .pine: ColorToken(light: RGBA(0x0f6b5c), dark: RGBA(0x5fcdb6))
		case .graphite: ColorToken(light: RGBA(0x4b4b55), dark: RGBA(0xb9b9c4))
		}
	}

	/// What `accentFill` resolves to. Its text is `textOnAccent`.
	public var fill: ColorToken {
		switch self {
		case .indigo: ColorToken(light: RGBA(0x23169c), dark: RGBA(0x3b2fc0))
		case .cerulean: ColorToken(light: RGBA(0x00688b), dark: RGBA(0x00688b))
		case .pine: ColorToken(light: RGBA(0x0f6b5c), dark: RGBA(0x0f6b5c))
		case .graphite: ColorToken(light: RGBA(0x4b4b55), dark: RGBA(0x5b5b67))
		}
	}

	/// What `accentSoft` resolves to: the ink at a low alpha.
	public var soft: ColorToken {
		ColorToken(light: ink.light.with(alpha: 0.1), dark: ink.dark.with(alpha: 0.14))
	}

	public static let `default` = AccentChoice.indigo
}

/// The person's accent, kept as an app preference (never in a budget file).
/// Reading `choice` inside a view's body registers with Observation, so every
/// view that draws with `.accent`, `.accentFill` or `.accentSoft` redraws
/// when it changes.
public final class AccentSelection: Observable, @unchecked Sendable {
	public static let storageKey = "accent"
	public static let shared = AccentSelection()

	private let registrar = ObservationRegistrar()
	private let current: OSAllocatedUnfairLock<AccentChoice>
	private let defaults: UserDefaults

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		current = OSAllocatedUnfairLock(initialState: defaults.string(forKey: Self.storageKey).flatMap(AccentChoice.init(rawValue:)) ?? .default)
	}

	public var choice: AccentChoice {
		get {
			registrar.access(self, keyPath: \.choice)
			return current.withLock { $0 }
		}
		set {
			registrar.withMutation(of: self, keyPath: \.choice) {
				current.withLock { $0 = newValue }
				defaults.set(newValue.rawValue, forKey: Self.storageKey)
			}
		}
	}
}
