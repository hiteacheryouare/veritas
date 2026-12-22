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
	var action: (title: String, run: () -> Void)?
	var isActionDisabled = false
	var identifier = "screenState"
	@State private var isLoadingShown = false

	var body: some View {
		Group {
			switch kind {
			case .loading:
				// A load that finishes inside the ready gate never flashes a spinner.
				VStack(spacing: Spacing.s3) {
					ProgressView()
						.controlSize(.small)
						.accessibilityLabel("Loading")
					LoadingLine(pool: DelightWords.loadingLines)
				}
				.shown(isLoadingShown)
				.task {
					try? await Task.sleep(for: .seconds(Motion.Duration.readyGate))
					Motion.perform(.fast) { isLoadingShown = true }
				}
				.accessibilityHidden(!isLoadingShown)
			case .empty(let title, let message, let emoji, let symbol):
				EmptyState(title, emoji: emoji, symbol: symbol, message: message) { actionButton }
			case .rotating(let titles, let message, let symbol):
				EmptyState(titles: titles, symbol: symbol, message: message) { actionButton }
			}
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(identifier)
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
