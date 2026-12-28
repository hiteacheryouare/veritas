import Foundation

/// The app's first-time hints and coach marks, and whether onboarding has run.
/// These are app preferences, never part of a budget.
public struct FirstTimeHints {
	public static let onboardingSeenKey = "onboardingSeen"

	/// Every hint that shows once. Onboarding itself is not one: it stays seen.
	static let hintKeys = [GuidedTour.finishedKey]

	private let defaults: UserDefaults
	private let preferences: UserDefaults

	public init(defaults: UserDefaults, preferences: UserDefaults = AppPreferences.store) {
		self.defaults = defaults
		self.preferences = preferences
	}

	public var hasSeenOnboarding: Bool {
		get { defaults.bool(forKey: Self.onboardingSeenKey) }
		nonmutating set { defaults.set(newValue, forKey: Self.onboardingSeenKey) }
	}

	/// The onboarding answer, as how much help the screens show.
	public var experienceLevel: ExperienceLevel {
		get { ExperienceLevel.stored(in: preferences) }
		nonmutating set { preferences.set(newValue.rawValue, forKey: ExperienceLevel.storageKey) }
	}

	/// The experience question was answered or closed once on this Mac, or its setting changed.
	public var hasExperienceLevel: Bool { preferences.object(forKey: ExperienceLevel.storageKey) != nil }

	/// Settings, Celebrations & nudges: brings every hint and coach mark back.
	public func resetAll() {
		for key in Self.hintKeys {
			defaults.removeObject(forKey: key)
		}
	}
}
