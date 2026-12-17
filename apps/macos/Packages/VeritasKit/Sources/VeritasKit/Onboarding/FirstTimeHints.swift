import Foundation

/// The app's first-time hints and coach marks, and whether onboarding has run.
/// These are app preferences, never part of a budget.
public struct FirstTimeHints {
	public static let onboardingSeenKey = "onboardingSeen"

	/// Every hint that shows once. Onboarding itself is not one: it stays seen.
	static let hintKeys = [GuidedTour.finishedKey]

	private let defaults: UserDefaults

	public init(defaults: UserDefaults) {
		self.defaults = defaults
	}

	public var hasSeenOnboarding: Bool {
		get { defaults.bool(forKey: Self.onboardingSeenKey) }
		nonmutating set { defaults.set(newValue, forKey: Self.onboardingSeenKey) }
	}

	/// The onboarding answer, as how much help the screens show.
	public var experienceLevel: ExperienceLevel {
		get { ExperienceLevel.stored() }
		nonmutating set { AppPreferences.store.set(newValue.rawValue, forKey: ExperienceLevel.storageKey) }
	}

	/// Settings, Celebrations & nudges: brings every hint and coach mark back.
	public func resetAll() {
		for key in Self.hintKeys {
			defaults.removeObject(forKey: key)
		}
	}
}
