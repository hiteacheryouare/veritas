import SwiftUI
import VeritasDesign
import VeritasKit

/// A drawing that plays once and then rests.
enum OneTimeEffect {
	case assigned, goalReached, loanPaidOff, cardSpent
	case coin, frost, stamp, yearRoll
}

extension EnvironmentValues {
	/// Told the moment a one-time effect starts. Tests watch it because an
	/// effect this short can start and end between two looks at the screen.
	@Entry var effectStarted: (@MainActor (OneTimeEffect) -> Void)? = nil
}

/// Where a one-time drawing stands.
enum PlayPhase: Equatable {
	/// Due, but nobody could see it yet.
	case waiting
	case playing(Date)
	case rested

	var start: Date? {
		if case .playing(let start) = self { start } else { nil }
	}
}

/// Plays a drawing once per event (`SeasonalPlays`), the first time its window is active and clear
/// of the launch logo. Under Reduce Motion it never plays and its event isn't used up.
struct OncePerEvent<Content: View>: View {
	let effect: OneTimeEffect
	let name: String
	/// What the play is recorded under, or `nil` when there's nothing to play.
	let marker: String?
	var isPreview = false
	@ViewBuilder let content: (PlayPhase) -> Content
	@State private var played: (event: String, start: Date)?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.holdsStill) private var holdsStill
	@Environment(\.controlActiveState) private var activeState
	@Environment(\.launchCovers) private var isCovered
	@Environment(\.effectStarted) private var effectStarted

	private var event: String? { marker.map { "\(name) \($0) \(isPreview)" } }

	private var phase: PlayPhase {
		guard let marker else { return .rested }
		if let played, played.event == event { return .playing(played.start) }
		guard !(holdsStill ?? systemReduceMotion), SeasonalPlays().isDue(name, marker: marker, isPreview: isPreview) else { return .rested }
		return .waiting
	}

	var body: some View {
		let phase = phase
		// An empty view never runs its `onChange`, and content may be empty while it waits.
		ZStack { content(phase) }
			.onChange(of: phase == .waiting && activeState != .inactive && !isCovered ? event : nil, initial: true) { _, due in
				guard let due, let marker else { return }
				// Another window may have played it while this one waited.
				guard SeasonalPlays().isDue(name, marker: marker, isPreview: isPreview) else { return played = (due, .distantPast) }
				SeasonalPlays().record(name, marker: marker, isPreview: isPreview)
				played = (due, .now)
				effectStarted?(effect)
			}
			.onChange(of: event) { _, event in
				if event != played?.event { played = nil }
			}
	}
}
