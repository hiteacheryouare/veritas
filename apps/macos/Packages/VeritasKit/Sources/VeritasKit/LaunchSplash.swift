import Foundation
import Observation

/// The logo that covers the window while a launch reopens the last budget
/// (design/motion.md, launch). It hands off only once its animation and the
/// reopen have both finished, so the empty state never shows on the way.
@MainActor
@Observable
public final class LaunchSplash {
	public enum Style: Hashable, Sendable {
		/// The first launch on this Mac: the coin draws on and the wordmark wipes in.
		case drawOn
		/// Every later launch: the lockup fades up and holds.
		case appear
		/// Reduce Motion: a quick fade in and out.
		case fade
	}

	public enum Stage: Hashable, Sendable {
		case playing
		/// The animation is over but the budget is still opening, so the logo stays.
		case holding
		/// The logo moves into its place as the window's content arrives.
		case handingOff
		case done
	}

	/// Set once the draw-on has played to its end, or been skipped, on this Mac.
	public static let drawnOnKey = "LaunchSplashDrawnOn"

	public let style: Style
	/// Test-only: how long the logo stays up after its animation unless skipped.
	public let hold: Duration?
	public private(set) var stage = Stage.playing
	/// Where the logo went as it handed off. `nil` until then, and when it had nowhere to land.
	public private(set) var landing: CGRect?
	private var hasPlayed = false
	private var hasOpened = false
	private var wasSkipped = false
	private let defaults: UserDefaults

	/// Reduce Motion doesn't use up the first launch: the draw-on still plays
	/// the first time Veritas opens with it off.
	public init(defaults: UserDefaults, reduceMotion: Bool, hold: Duration? = nil) {
		self.defaults = defaults
		self.hold = hold
		if reduceMotion {
			style = .fade
		} else if defaults.bool(forKey: Self.drawnOnKey) {
			style = .appear
		} else {
			style = .drawOn
		}
	}

	/// Quitting mid-draw leaves the draw-on for the next launch.
	private func recordDrawOn() {
		if style == .drawOn { defaults.set(true, forKey: Self.drawnOnKey) }
	}

	public var isShown: Bool { stage != .done }

	public func animationFinished() {
		recordDrawOn()
		hasPlayed = true
		advance()
	}

	/// The budget is usable as soon as its phase leaves `.working`. Later work
	/// in the open (maintenance, a due backup) never holds the logo.
	public func phaseChanged(to phase: WorkspaceModel.Phase) {
		if phase != .working { openFinished() }
	}

	public func openFinished() {
		hasOpened = true
		advance()
	}

	/// A click or key press. It goes straight to the window, with no handoff,
	/// unless the budget is still opening; then the logo holds until it opens.
	public func skip() {
		wasSkipped = true
		hasPlayed = true
		recordDrawOn()
		if stage == .handingOff {
			stage = .done
		} else {
			advance()
		}
	}

	public func handoffStarted(toward landing: CGRect?) {
		self.landing = landing
	}

	public func handoffFinished() {
		if stage == .handingOff { stage = .done }
	}

	private func advance() {
		guard stage == .playing || stage == .holding, hasPlayed else { return }
		if !hasOpened {
			stage = .holding
		} else {
			stage = wasSkipped ? .done : .handingOff
		}
	}
}
