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
	/// Said under the spinner in place of a rotating line.
	var line: String?
	var action: (title: String, run: () -> Void)?
	var isActionDisabled = false
	var identifier = "screenState"
	@State private var isLoadingShown = false
	@State private var isLineShown = false

	var body: some View {
		Group {
			switch kind {
			case .loading:
				VStack(spacing: Spacing.s3) {
					WorkingMark("Loading")
					if let line {
						Text(line)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.shown(isLineShown)
							.busyGate(true, after: Motion.Duration.loadingLineDelay, shows: $isLineShown)
					} else {
						LoadingLine(pool: DelightWords.loadingLines)
					}
				}
				.shown(isLoadingShown)
				.busyGate(true, says: line, shows: $isLoadingShown)
				.accessibilityHidden(!isLoadingShown)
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
