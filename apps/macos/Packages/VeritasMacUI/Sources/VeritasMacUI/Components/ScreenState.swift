import SwiftUI
import VeritasDesign
import VeritasKit

/// What a screen shows in place of its content: loading, or nothing to show yet.
/// Every screen uses this one view, centered in its content area.
struct ScreenState: View {
	enum Kind {
		case loading
		case empty(title: String, message: String? = nil, emoji: String? = nil, symbol: String = "tray")
		/// An empty screen whose title rotates per visit (design/system.md §9).
		case rotating(titles: [String], message: String, symbol: String)
	}

	let kind: Kind
	var line: String?
	/// A wait that has the whole page draws a rosette once it runs long.
	var isFullPage = false
	/// How far the work has got, 0 to 1, when its size is known.
	var progress: Double?
	/// How long before the spinner shows.
	var delay = Motion.Duration.readyGate
	var action: (title: String, run: () -> Void)?
	var isActionDisabled = false
	var identifier = "screenState"

	var body: some View {
		Group {
			switch kind {
			case .loading:
				WaitView(line: line, isFullPage: isFullPage, progress: progress, delay: delay)
			case .empty(let title, let message, let emoji, let symbol):
				EmptyState(title, emoji: emoji, symbol: symbol, message: message) { actionButton }
			case .rotating(let titles, let message, let symbol):
				EmptyState(titles: titles, symbol: symbol, message: message) { actionButton }
			}
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.containerIdentifier(identifier)
	}

	@ViewBuilder private var actionButton: some View {
		if let action {
			Button(action.title, action: action.run)
				.buttonStyle(.primary)
				.disabled(isActionDisabled)
				.accessibilityIdentifier("\(identifier).action")
		}
	}
}

/// A spinner, then one line under it once the wait runs long. With the whole page to itself, a long wait draws a rosette
/// in the spinner's place.
struct WaitView: View {
	static let label = "Loading"

	let line: String?
	var isFullPage = false
	var progress: Double?
	var delay = Motion.Duration.readyGate
	@State private var isShown = false
	@State private var isLong = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var drawsRosette: Bool { isFullPage && isLong }

	var body: some View {
		VStack(spacing: Spacing.s3) {
			ZStack {
				if drawsRosette {
					WaitRosette(fraction: progress, label: Self.label)
						.motionTransition(.fade)
				} else {
					WorkingMark(Self.label)
						.motionTransition(.fade)
				}
			}
			.frame(minHeight: isFullPage ? WaitRosette.size : nil)
			HStack(spacing: Spacing.s2) {
				if drawsRosette, reduceMotion, progress == nil { WorkingMark() }
				if let line {
					Text(line)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.shown(isLong)
				} else {
					LoadingLine(pool: DelightWords.loadingLines)
				}
			}
		}
		.shown(isShown)
		.busyGate(true, after: delay, says: line, shows: $isShown)
		.busyGate(true, after: Motion.Duration.loadingLineDelay, shows: $isLong)
		.accessibilityHidden(!isShown)
	}
}

extension View {
	/// The page's spinner while its figures load. Once it shows it stays long enough to see, with what loaded dim under it.
	func waits(_ isLoading: Bool) -> some View {
		modifier(PageWait(isLoading: isLoading))
	}
}

private struct PageWait: ViewModifier {
	let isLoading: Bool
	@State private var isShown = false

	func body(content: Content) -> some View {
		content
			.opacity(isShown && !isLoading ? Motion.Duration.staleOpacity : 1)
			.overlay {
				if isLoading || isShown { ScreenState(kind: .loading, isFullPage: true) }
			}
			.busyGate(isLoading, shows: $isShown)
	}
}
